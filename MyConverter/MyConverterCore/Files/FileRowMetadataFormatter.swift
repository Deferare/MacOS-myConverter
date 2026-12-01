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
            [dimensionsText, durationText].compactMap { $0 }
        }
    }

    private static let cache = Mutex(BoundedKeyedCache<SourceMetadata>(maxEntries: 512))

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

        if let duration = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(duration)
            if seconds.isFinite, seconds > 0 {
                durationSeconds = seconds
            }
            durationText = FileRowMetadataFormatter.formatDuration(seconds)
        }

        let loadedVideoTracks = try? await asset.loadTracks(withMediaType: .video)
        if let videoTrack = loadedVideoTracks?.first,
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
                let subType = CMFormatDescriptionGetMediaSubType(description)
                videoCodec = videoCodecName(from: subType)
                videoProResProfile = proResProfileName(from: subType)
                let traits = videoFormatTraits(from: description, subType: subType)
                videoIsHDR = traits.isHDR
                videoIsTenBit = traits.isTenBit
                videoHasAlpha = traits.hasAlpha
            }
        }

        if let loadedAudioTracks = try? await asset.loadTracks(withMediaType: .audio) {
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
                        if asbd.mSampleRate.isFinite, asbd.mSampleRate > 0 {
                            audioSampleRateHz = Int(asbd.mSampleRate.rounded())
                        }
                        if asbd.mChannelsPerFrame > 0 {
                            audioChannelCount = Int(asbd.mChannelsPerFrame)
                        }
                        if asbd.mBitsPerChannel > 0 {
                            audioBitsPerChannel = Int(asbd.mBitsPerChannel)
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
        if (loadedVideoTracks?.isEmpty ?? true),
           hasAudioTrack == true,
           let commonMetadata = try? await asset.load(.commonMetadata) {
            var artworkTotal: Int64 = 0
            for item in commonMetadata where item.commonKey == .commonKeyArtwork {
                if let data = try? await item.load(.dataValue), !data.isEmpty {
                    artworkTotal += Int64(data.count)
                }
            }
            if artworkTotal > 0 {
                attachedPictureBytes = artworkTotal
            }
        }

        // Lightweight binary header fallback for containers AVFoundation cannot probe (MKV, WebM, OGG, Opus, FLAC).
        if durationSeconds == nil || (videoCodec == nil && audioCodec == nil) {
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
        let hasAlpha = properties[kCGImagePropertyHasAlpha] as? Bool
        let bitsPerComponent = (properties[kCGImagePropertyDepth] as? NSNumber)?.intValue
        return (width, height, frameCount, hasAlpha, bitsPerComponent)
    }
}

// MARK: - Lightweight Binary Container Header Probe (FLAC / OGG / Opus / Matroska / WebM)

nonisolated enum LightweightContainerHeaderProbe {
    struct ProbedMetadata: Sendable {
        var durationSeconds: Double?
        var pixelWidth: Int?
        var pixelHeight: Int?
        var nominalFrameRate: Double?
        var videoCodec: String?
        var audioCodec: String?
        var audioBitRateBps: Double?
        var audioSampleRateHz: Int?
        var audioChannelCount: Int?
        var audioBitsPerChannel: Int?
        var hasAudioTrack: Bool?
        var audioTrackCount: Int?
        var audioCodecs: [String]?
    }

    static func probe(url: URL, fileSizeBytes: Int64?) -> ProbedMetadata? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        guard let head = try? handle.read(upToCount: 131_072), head.count >= 12 else {
            return nil
        }

        // 1. FLAC ("fLaC")
        if head[0] == 0x66 && head[1] == 0x4C && head[2] == 0x61 && head[3] == 0x43 {
            return parseFLAC(head: head)
        }

        // 2. OGG ("OggS") - Opus, Vorbis, Ogg FLAC, Theora
        if head[0] == 0x4F && head[1] == 0x67 && head[2] == 0x67 && head[3] == 0x53 {
            let tail: Data
            if let fileSizeBytes, fileSizeBytes > Int64(head.count) {
                let tailLen = min(Int64(65_536), fileSizeBytes)
                let offset = UInt64(max(0, fileSizeBytes - tailLen))
                if (try? handle.seek(toOffset: offset)) != nil,
                   let readTail = try? handle.read(upToCount: Int(tailLen)) {
                    tail = readTail
                } else {
                    tail = head
                }
            } else {
                tail = head
            }
            return parseOGG(head: head, tail: tail)
        }

        // 3. Matroska / WebM (EBML magic: 0x1A 0x45 0xDF 0xA3)
        if head[0] == 0x1A && head[1] == 0x45 && head[2] == 0xDF && head[3] == 0xA3 {
            return parseMatroska(head: head)
        }

        return nil
    }

    // MARK: FLAC

    private static func parseFLAC(head: Data) -> ProbedMetadata? {
        // STREAMINFO block must be the first metadata block at offset 4 (4-byte header + 34-byte body)
        guard head.count >= 42 else { return nil }
        let blockType = head[4] & 0x7F
        guard blockType == 0 else { return nil }
        let blockLength = (Int(head[5]) << 16) | (Int(head[6]) << 8) | Int(head[7])
        guard blockLength >= 34 else { return nil }

        // Bytes 18..25 of STREAMINFO (offset 8 + 10 = 18):
        // 20 bits sampleRate, 3 bits (channels-1), 5 bits (bitsPerSample-1), 36 bits totalSamples
        let b0 = UInt64(head[18])
        let b1 = UInt64(head[19])
        let b2 = UInt64(head[20])
        let b3 = UInt64(head[21])
        let b4 = UInt64(head[22])
        let b5 = UInt64(head[23])
        let b6 = UInt64(head[24])
        let b7 = UInt64(head[25])

        let sampleRate = Int((b0 << 12) | (b1 << 4) | (b2 >> 4))
        let channels = Int(((b2 >> 1) & 0x07) + 1)
        let bitsPerSample = Int((((b2 & 0x01) << 4) | (b3 >> 4)) + 1)
        let totalSamples = ((b3 & 0x0F) << 32) | (b4 << 24) | (b5 << 16) | (b6 << 8) | b7

        guard sampleRate > 0 else { return nil }
        var result = ProbedMetadata()
        result.audioCodec = "flac"
        result.audioCodecs = ["flac"]
        result.audioSampleRateHz = sampleRate
        result.audioChannelCount = channels
        result.audioBitsPerChannel = bitsPerSample
        result.hasAudioTrack = true
        result.audioTrackCount = 1
        if totalSamples > 0 {
            result.durationSeconds = Double(totalSamples) / Double(sampleRate)
        }
        return result
    }

    // MARK: OGG (Opus / Vorbis / Ogg FLAC)

    private static func parseOGG(head: Data, tail: Data) -> ProbedMetadata? {
        guard head.count >= 28 else { return nil }
        let pageSegments = Int(head[26])
        let payloadOffset = 27 + pageSegments
        guard payloadOffset + 8 <= head.count else { return nil }

        var result = ProbedMetadata()
        var granuleRate: Double?
        var preSkipSamples: UInt64 = 0

        let payload = head.subdata(in: payloadOffset..<min(head.count, payloadOffset + 64))
        if payload.count >= 19, String(data: payload.prefix(8), encoding: .ascii) == "OpusHead" {
            let channels = Int(payload[9])
            preSkipSamples = UInt64(payload[10]) | (UInt64(payload[11]) << 8)
            result.audioCodec = "opus"
            result.audioCodecs = ["opus"]
            result.audioSampleRateHz = 48_000
            result.audioChannelCount = max(1, channels)
            result.hasAudioTrack = true
            result.audioTrackCount = 1
            granuleRate = 48_000.0
        } else if payload.count >= 28,
                  payload[0] == 0x01,
                  String(data: payload.subdata(in: 1..<7), encoding: .ascii) == "vorbis" {
            let channels = Int(payload[11])
            let sampleRate = Int(readUInt32LE(payload, at: 12))
            let nominalBitrate = Int(bitPattern: UInt(readUInt32LE(payload, at: 20)))
            result.audioCodec = "vorbis"
            result.audioCodecs = ["vorbis"]
            if sampleRate > 0 {
                result.audioSampleRateHz = sampleRate
                granuleRate = Double(sampleRate)
            }
            if channels > 0 {
                result.audioChannelCount = channels
            }
            if nominalBitrate > 0 && nominalBitrate < 2_000_000 {
                result.audioBitRateBps = Double(nominalBitrate)
            }
            result.hasAudioTrack = true
            result.audioTrackCount = 1
        } else if payload.count >= 5,
                  payload[0] == 0x7F,
                  String(data: payload.subdata(in: 1..<5), encoding: .ascii) == "FLAC" {
            result.audioCodec = "flac"
            result.audioCodecs = ["flac"]
            result.hasAudioTrack = true
            result.audioTrackCount = 1
        } else {
            return nil
        }

        if let granuleRate, granuleRate > 0, let lastGranule = findLastOggGranulePosition(in: tail) {
            if lastGranule > preSkipSamples {
                result.durationSeconds = Double(lastGranule - preSkipSamples) / granuleRate
            }
        }
        return result
    }

    private static func findLastOggGranulePosition(in data: Data) -> UInt64? {
        guard data.count >= 27 else { return nil }
        var idx = data.count - 27
        while idx >= 0 {
            if data[idx] == 0x4F && data[idx + 1] == 0x67 && data[idx + 2] == 0x67 && data[idx + 3] == 0x53 {
                let granule = readUInt64LE(data, at: idx + 6)
                if granule != UInt64.max && granule > 0 {
                    return granule
                }
            }
            idx -= 1
        }
        return nil
    }

    // MARK: Matroska / WebM (EBML)

    private static func parseMatroska(head: Data) -> ProbedMetadata? {
        var result = ProbedMetadata()
        var timecodeScaleNs: Double = 1_000_000.0
        var rawDuration: Double?
        var audioCodecs: [String] = []
        var audioTrackCount = 0

        var cursor = 0
        // Skip EBML header element
        guard let (ebmlID, _, ebmlBodyEnd) = readEBMLElement(head, at: cursor, limit: head.count),
              ebmlID == 0x1A45DFA3 else {
            return nil
        }
        cursor = ebmlBodyEnd

        // Enter Segment (0x18538067)
        guard cursor < head.count,
              let (segID, segBodyStart, _) = readEBMLElement(head, at: cursor, limit: head.count),
              segID == 0x18538067 else {
            return nil
        }
        cursor = segBodyStart

        // Scan top-level Segment children (Info 0x1549A966, Tracks 0x1654AE6B) until Cluster (0x1F43B675)
        while cursor < head.count {
            guard let (elemID, bodyStart, bodyEnd) = readEBMLElement(head, at: cursor, limit: head.count) else { break }
            if elemID == 0x1F43B675 { break } // Cluster starts media payloads

            if elemID == 0x1549A966 { // Info
                var infoCursor = bodyStart
                while infoCursor < bodyEnd {
                    guard let (id, valStart, valEnd) = readEBMLElement(head, at: infoCursor, limit: bodyEnd) else { break }
                    if id == 0x2AD7B1 { // TimecodeScale
                        let scale = readEBMLUInt(head, from: valStart, to: valEnd)
                        if scale > 0 { timecodeScaleNs = Double(scale) }
                    } else if id == 0x4489 { // Duration (float32 or float64)
                        rawDuration = readEBMLFloat(head, from: valStart, to: valEnd)
                    }
                    if valEnd <= infoCursor { break }
                    infoCursor = valEnd
                }
            } else if elemID == 0x1654AE6B { // Tracks
                var tracksCursor = bodyStart
                while tracksCursor < bodyEnd {
                    guard let (id, entryStart, entryEnd) = readEBMLElement(head, at: tracksCursor, limit: bodyEnd) else { break }
                    if id == 0xAE { // TrackEntry
                        parseMatroskaTrackEntry(
                            head,
                            from: entryStart,
                            to: entryEnd,
                            result: &result,
                            audioCodecs: &audioCodecs,
                            audioTrackCount: &audioTrackCount
                        )
                    }
                    if entryEnd <= tracksCursor { break }
                    tracksCursor = entryEnd
                }
            }
            if bodyEnd <= cursor { break }
            cursor = bodyEnd
        }

        if let rawDuration, rawDuration.isFinite, rawDuration > 0 {
            let seconds = (rawDuration * timecodeScaleNs) / 1_000_000_000.0
            if seconds.isFinite, seconds > 0 {
                result.durationSeconds = seconds
            }
        }
        if audioTrackCount > 0 {
            result.hasAudioTrack = true
            result.audioTrackCount = audioTrackCount
            if !audioCodecs.isEmpty {
                result.audioCodecs = audioCodecs
            }
        } else if result.videoCodec != nil {
            result.hasAudioTrack = false
            result.audioTrackCount = 0
        }

        if result.durationSeconds == nil && result.videoCodec == nil && result.audioCodec == nil {
            return nil
        }
        return result
    }

    private static func parseMatroskaTrackEntry(
        _ data: Data,
        from start: Int,
        to end: Int,
        result: inout ProbedMetadata,
        audioCodecs: inout [String],
        audioTrackCount: inout Int
    ) {
        var trackType: UInt64 = 0
        var codecID: String?
        var defaultDurationNs: UInt64 = 0
        var videoW: Int?
        var videoH: Int?
        var audioRate: Int?
        var audioCh: Int?
        var audioBits: Int?

        var cursor = start
        while cursor < end {
            guard let (id, valStart, valEnd) = readEBMLElement(data, at: cursor, limit: end) else { break }
            switch id {
            case 0x83: // TrackType (1 = video, 2 = audio)
                trackType = readEBMLUInt(data, from: valStart, to: valEnd)
            case 0x86: // CodecID
                codecID = String(data: data.subdata(in: valStart..<valEnd), encoding: .ascii)?
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\0 "))
            case 0x23E383: // DefaultDuration (nanoseconds per frame)
                defaultDurationNs = readEBMLUInt(data, from: valStart, to: valEnd)
            case 0xE0: // Video settings
                var vc = valStart
                while vc < valEnd {
                    guard let (vid, vstart, vend) = readEBMLElement(data, at: vc, limit: valEnd) else { break }
                    if vid == 0xB0 {
                        videoW = Int(exactly: readEBMLUInt(data, from: vstart, to: vend))
                    } else if vid == 0xBA {
                        videoH = Int(exactly: readEBMLUInt(data, from: vstart, to: vend))
                    }
                    if vend <= vc { break }
                    vc = vend
                }
            case 0xE1: // Audio settings
                var ac = valStart
                while ac < valEnd {
                    guard let (aid, astart, aend) = readEBMLElement(data, at: ac, limit: valEnd) else { break }
                    if aid == 0xB5,
                       let sr = readEBMLFloat(data, from: astart, to: aend),
                       sr.isFinite, sr > 0, sr <= 1_000_000 {
                        audioRate = Int(sr.rounded())
                    } else if aid == 0x9F {
                        audioCh = Int(exactly: readEBMLUInt(data, from: astart, to: aend))
                    } else if aid == 0x6264 {
                        audioBits = Int(exactly: readEBMLUInt(data, from: astart, to: aend))
                    }
                    if aend <= ac { break }
                    ac = aend
                }
            default:
                break
            }
            if valEnd <= cursor { break }
            cursor = valEnd
        }

        if trackType == 1, result.videoCodec == nil {
            result.videoCodec = mapMatroskaVideoCodec(codecID)
            if let videoW, let videoH, videoW > 0, videoH > 0 {
                result.pixelWidth = videoW
                result.pixelHeight = videoH
            }
            if defaultDurationNs > 0 {
                let fps = 1_000_000_000.0 / Double(defaultDurationNs)
                if fps.isFinite && fps >= 1.0 && fps <= 240.0 {
                    result.nominalFrameRate = fps
                }
            }
        } else if trackType == 2 {
            audioTrackCount += 1
            let mapped = mapMatroskaAudioCodec(codecID, bits: audioBits)
            if let mapped {
                audioCodecs.append(mapped)
            }
            if result.audioCodec == nil {
                result.audioCodec = mapped
                result.audioSampleRateHz = audioRate
                result.audioChannelCount = audioCh
                result.audioBitsPerChannel = audioBits
            }
        }
    }

    private static func mapMatroskaVideoCodec(_ codecID: String?) -> String? {
        guard let id = codecID?.uppercased() else { return nil }
        if id == "V_VP9" { return "vp9" }
        if id == "V_VP8" { return "vp8" }
        if id == "V_AV1" { return "av1" }
        if id == "V_MPEG4/ISO/AVC" { return "h264" }
        if id == "V_MPEGH/ISO/HEVC" { return "hevc" }
        if id.hasPrefix("V_MPEG4/") { return "mpeg4" }
        if id == "V_MPEG2" { return "mpeg2video" }
        if id == "V_PRORES" { return "prores" }
        if id == "V_MJPEG" { return "mjpeg" }
        if id == "V_THEORA" { return "theora" }
        return nil
    }

    private static func mapMatroskaAudioCodec(_ codecID: String?, bits: Int?) -> String? {
        guard let id = codecID?.uppercased() else { return nil }
        if id == "A_OPUS" { return "opus" }
        if id == "A_VORBIS" { return "vorbis" }
        if id.hasPrefix("A_AAC") { return "aac" }
        if id == "A_FLAC" { return "flac" }
        if id == "A_ALAC" { return "alac" }
        if id == "A_MPEG/L3" { return "mp3" }
        if id == "A_AC3" { return "ac3" }
        if id == "A_EAC3" { return "eac3" }
        if id == "A_PCM/FLOAT/IEEE" { return "pcm_f32le" }
        if id == "A_PCM/INT/LIT" { return (bits ?? 16) >= 24 ? "pcm_s24le" : "pcm_s16le" }
        if id == "A_PCM/INT/BIG" { return (bits ?? 16) >= 24 ? "pcm_s24be" : "pcm_s16be" }
        return nil
    }

    private static func readEBMLElement(
        _ data: Data,
        at offset: Int,
        limit: Int
    ) -> (id: UInt32, bodyStart: Int, bodyEnd: Int)? {
        let bound = min(limit, data.count)
        guard offset >= 0, offset < bound else { return nil }
        let firstIDByte = data[offset]
        guard firstIDByte != 0 else { return nil }
        let idLen = firstIDByte.leadingZeroBitCount + 1
        guard idLen <= 4, offset + idLen < bound else { return nil }
        var id: UInt32 = 0
        for i in 0..<idLen {
            id = (id << 8) | UInt32(data[offset + i])
        }

        let sizeOffset = offset + idLen
        guard sizeOffset < bound else { return nil }
        let firstSizeByte = data[sizeOffset]
        guard firstSizeByte != 0 else { return nil }
        let sizeLen = firstSizeByte.leadingZeroBitCount + 1
        guard sizeLen <= 8, sizeOffset + sizeLen <= bound else { return nil }

        let mask: UInt8 = sizeLen == 8 ? 0x00 : UInt8(0xFF >> sizeLen)
        var size = UInt64(firstSizeByte & mask)
        for i in 1..<sizeLen {
            size = (size << 8) | UInt64(data[sizeOffset + i])
        }
        let bodyStart = sizeOffset + sizeLen
        let remaining = bound - bodyStart
        guard remaining >= 0 else { return nil }
        let bodyEnd = bodyStart + Int(min(size, UInt64(remaining)))
        return (id, bodyStart, bodyEnd)
    }

    private static func readEBMLUInt(_ data: Data, from start: Int, to end: Int) -> UInt64 {
        guard start >= 0, end >= start, end <= data.count else { return 0 }
        let len = min(8, end - start)
        var value: UInt64 = 0
        for i in 0..<len {
            value = (value << 8) | UInt64(data[start + i])
        }
        return value
    }

    private static func readEBMLFloat(_ data: Data, from start: Int, to end: Int) -> Double? {
        let len = end - start
        if len == 4 {
            let raw = UInt32(readEBMLUInt(data, from: start, to: end))
            return Double(Float(bitPattern: raw))
        }
        if len == 8 {
            let raw = readEBMLUInt(data, from: start, to: end)
            return Double(bitPattern: raw)
        }
        return nil
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        var val: UInt64 = 0
        for i in 0..<8 {
            val |= UInt64(data[offset + i]) << (i * 8)
        }
        return val
    }
}
