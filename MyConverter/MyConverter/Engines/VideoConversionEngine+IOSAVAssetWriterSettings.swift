#if os(iOS)
import AudioToolbox
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Synchronization
import VideoToolbox

extension VideoConversionEngine {
    nonisolated static func makeIOSVideoWriterSettings(
        codecType: AVVideoCodecType,
        width: Int,
        height: Int,
        effectiveFPS: Double,
        outputSettings: VideoOutputSettings,
        preservesHDR: Bool,
        preservesTenBit: Bool,
        needsHDRToSDRToneMap: Bool = false,
        sourceFormatDescriptions: [CMFormatDescription],
        sourceWidth: Int?,
        sourceHeight: Int?,
        sourceFPS: Double?,
        sourceBitRateBps: Double?,
        sourceCodecTier: FFmpegVideoEncodingSupport.SourceVideoCodecTier,
        lowMemoryProfile: Bool = false
    ) -> [String: Any] {
        var settings: [String: Any] = [
            AVVideoCodecKey: codecType,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill
        ]

        let isProRes = codecType == .proRes422
            || codecType == .proRes422HQ
            || codecType == .proRes422LT
            || codecType == .proRes422Proxy
            || codecType == .proRes4444
        let isHEVCFamily = codecType == .hevc || codecType == .hevcWithAlpha
        let exceeds4K = max(width, height) > 3840 || min(width, height) > 2160

        if !isProRes {
            let clampedExpectedFPS = (effectiveFPS.isFinite && effectiveFPS > 0)
                ? min(max(effectiveFPS, 1.0), 1_000.0)
                : 30.0
            var compression: [String: Any] = [
                AVVideoAllowFrameReorderingKey: !lowMemoryProfile,
                AVVideoExpectedSourceFrameRateKey: max(1, Int(clampedExpectedFPS.rounded()))
            ]
            if lowMemoryProfile {
                // Eliminate multi-frame reorder buffering inside mediaserverd while preserving
                // full resolution, 10-bit HDR profile, and target bitrate.
                compression[kVTCompressionPropertyKey_MaxFrameDelayCount as String] = 0
            } else {
                compression[kVTCompressionPropertyKey_MaximizePowerEfficiency as String] = false
                if exceeds4K {
                    // Keep B-frame reordering for full quality while capping lookahead frame pool
                    // so 8K 10-bit surfaces do not exhaust mediaserverd memory.
                    compression[kVTCompressionPropertyKey_MaxFrameDelayCount as String] = 2
                }
            }
            if let explicitKbps = outputSettings.videoBitRateKbps, explicitKbps > 0 {
                let clampedKbps = min(explicitKbps, 2_000_000)
                compression[AVVideoAverageBitRateKey] = clampedKbps * 1000
            } else {
                let kbps = FFmpegVideoEncodingSupport.recommendedIOSHardwareBitRateKbps(
                    isHEVC: isHEVCFamily,
                    outputWidth: width,
                    outputHeight: height,
                    outputFPS: effectiveFPS,
                    quality: outputSettings.videoQuality,
                    preservesHDR: preservesHDR,
                    sourceWidth: sourceWidth,
                    sourceHeight: sourceHeight,
                    sourceFPS: sourceFPS,
                    sourceBitRateBps: sourceBitRateBps,
                    sourceCodecTier: sourceCodecTier
                )
                compression[AVVideoAverageBitRateKey] = kbps * 1000
            }
            if codecType == .h264 {
                compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
            } else if codecType == .hevc {
                compression[AVVideoProfileLevelKey] = preservesTenBit
                    ? (kVTProfileLevel_HEVC_Main10_AutoLevel as String)
                    : (kVTProfileLevel_HEVC_Main_AutoLevel as String)
            } else if codecType == .hevcWithAlpha {
                compression[kVTCompressionPropertyKey_TargetQualityForAlpha as String] =
                    FFmpegVideoEncodingSupport.hevcAlphaQuality(for: outputSettings.videoQuality)
            }
            settings[AVVideoCompressionPropertiesKey] = compression
        }

        if let colorProps = resolvedIOSWriterColorProperties(
            from: sourceFormatDescriptions,
            preservesHDR: preservesHDR,
            needsHDRToSDRToneMap: needsHDRToSDRToneMap
        ) {
            settings[AVVideoColorPropertiesKey] = colorProps
        }

        return settings
    }

    nonisolated private static let supportedIOSWriterColorPrimaries: Set<String> = [
        AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoColorPrimaries_P3_D65,
        AVVideoColorPrimaries_SMPTE_C,
        AVVideoColorPrimaries_ITU_R_2020
    ]

    nonisolated private static let supportedIOSWriterSDRTransfers: Set<String> = [
        AVVideoTransferFunction_ITU_R_709_2
    ]

    nonisolated private static let supportedIOSWriterHDRTransfers: Set<String> = [
        AVVideoTransferFunction_ITU_R_2100_HLG,
        AVVideoTransferFunction_SMPTE_ST_2084_PQ
    ]

    nonisolated private static let supportedIOSWriterColorMatrices: Set<String> = [
        AVVideoYCbCrMatrix_ITU_R_709_2,
        AVVideoYCbCrMatrix_ITU_R_601_4,
        AVVideoYCbCrMatrix_ITU_R_2020
    ]

    nonisolated static func resolvedIOSCompositionColorProperties(
        from sourceFormatDescriptions: [CMFormatDescription]
    ) -> (primaries: String, transfer: String, matrix: String)? {
        guard let desc = sourceFormatDescriptions.first,
              let ext = CMFormatDescriptionGetExtensions(desc) as? [String: Any],
              let primaries = ext[kCVImageBufferColorPrimariesKey as String] as? String,
              let transfer = ext[kCVImageBufferTransferFunctionKey as String] as? String,
              let matrix = ext[kCVImageBufferYCbCrMatrixKey as String] as? String,
              supportedIOSWriterColorPrimaries.contains(primaries),
              supportedIOSWriterSDRTransfers.contains(transfer) || supportedIOSWriterHDRTransfers.contains(transfer),
              supportedIOSWriterColorMatrices.contains(matrix) else {
            return nil
        }
        return (primaries, transfer, matrix)
    }

    nonisolated static func resolvedIOSWriterColorProperties(
        from sourceFormatDescriptions: [CMFormatDescription],
        preservesHDR: Bool,
        needsHDRToSDRToneMap: Bool
    ) -> [String: Any]? {
        if preservesHDR {
            var colorProps: [String: Any] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
            ]
            if let desc = sourceFormatDescriptions.first,
               let ext = CMFormatDescriptionGetExtensions(desc) as? [String: Any] {
                if let primaries = ext[kCVImageBufferColorPrimariesKey as String] as? String,
                   supportedIOSWriterColorPrimaries.contains(primaries) {
                    colorProps[AVVideoColorPrimariesKey] = primaries
                }
                if let transfer = ext[kCVImageBufferTransferFunctionKey as String] as? String,
                   supportedIOSWriterHDRTransfers.contains(transfer) {
                    colorProps[AVVideoTransferFunctionKey] = transfer
                }
                if let matrix = ext[kCVImageBufferYCbCrMatrixKey as String] as? String,
                   supportedIOSWriterColorMatrices.contains(matrix) {
                    colorProps[AVVideoYCbCrMatrixKey] = matrix
                }
            }
            return colorProps
        }

        if needsHDRToSDRToneMap {
            return [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        }

        // Preserve source SDR color gamut (notably Display P3 on iPhone/iPad) instead of letting
        // AVAssetWriter default to BT.709.
        guard let desc = sourceFormatDescriptions.first,
              let ext = CMFormatDescriptionGetExtensions(desc) as? [String: Any],
              let primaries = ext[kCVImageBufferColorPrimariesKey as String] as? String,
              let transfer = ext[kCVImageBufferTransferFunctionKey as String] as? String,
              let matrix = ext[kCVImageBufferYCbCrMatrixKey as String] as? String,
              supportedIOSWriterColorPrimaries.contains(primaries),
              supportedIOSWriterSDRTransfers.contains(transfer),
              supportedIOSWriterColorMatrices.contains(matrix) else {
            return nil
        }
        return [
            AVVideoColorPrimariesKey: primaries,
            AVVideoTransferFunctionKey: transfer,
            AVVideoYCbCrMatrixKey: matrix
        ]
    }

    nonisolated static func makeIOSAudioWriterSettings(
        outputSettings: VideoOutputSettings,
        outputFileType: AVFileType,
        sourceFormatDescriptions: [CMFormatDescription],
        sourceEstimatedBitRateBps: Double? = nil
    ) -> (writerSettings: [String: Any], readerPCMSettings: [String: Any]) {
        var sourceSampleRate: Double = 48_000
        var sourceChannels: Int = 2
        var sourceBitDepth: Int = 16
        var sourceIsFloat = false
        var sourceIsLossless = false
        if let desc = sourceFormatDescriptions.first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
            if asbd.mSampleRate.isFinite, asbd.mSampleRate > 0, asbd.mSampleRate <= 1_000_000 {
                sourceSampleRate = asbd.mSampleRate
            }
            if asbd.mChannelsPerFrame > 0 {
                sourceChannels = Int(asbd.mChannelsPerFrame)
            }
            sourceBitDepth = resolvedLosslessSourceBitDepth(from: asbd)
            sourceIsFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
            sourceIsLossless = asbd.mFormatID == kAudioFormatAppleLossless
                || asbd.mFormatID == kAudioFormatLinearPCM
                || asbd.mFormatID == kAudioFormatFLAC
        }

        let channels = max(1, min(outputSettings.audioChannels ?? sourceChannels, 8))
        let requestedSampleRate = outputSettings.sampleRate.map(Double.init) ?? sourceSampleRate
        let candidates = outputSettings.audioCodecCandidates.map { $0.lowercased() }
        let prefersAutoLossless = candidates.isEmpty
            && outputSettings.audioBitRateKbps == nil
            && sourceIsLossless
            && (outputFileType == .mp4 || outputFileType == .mov || outputFileType == .m4v)

        if candidates.contains("alac") || prefersAutoLossless {
            let alacBitDepth = sourceBitDepth > 16 ? 24 : 16
            let channelLayoutData = makeAudioChannelLayoutData(
                channelCount: channels,
                sourceChannels: sourceChannels,
                sourceFormatDescriptions: sourceFormatDescriptions,
                targetFormatID: kAudioFormatAppleLossless
            )
            var writerSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatAppleLossless,
                AVSampleRateKey: requestedSampleRate,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitDepthHintKey: alacBitDepth
            ]
            var readerPCMSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: requestedSampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: alacBitDepth,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            if let channelLayoutData {
                writerSettings[AVChannelLayoutKey] = channelLayoutData
                readerPCMSettings[AVChannelLayoutKey] = channelLayoutData
            }
            return (writerSettings, readerPCMSettings)
        }

        if outputFileType == .mov, candidates.contains(where: { $0.hasPrefix("pcm_") }) {
            let prefersExplicitFloat32 = candidates.first.map { $0.hasPrefix("pcm_f32") || $0.hasPrefix("pcm_f64") } ?? false
            let wantsFloat32 = prefersExplicitFloat32 || (sourceIsFloat && sourceBitDepth >= 32)
            let pcmBitDepth = wantsFloat32 ? 32 : (sourceBitDepth > 16 ? 24 : 16)
            let channelLayoutData = makeAudioChannelLayoutData(
                channelCount: channels,
                sourceChannels: sourceChannels,
                sourceFormatDescriptions: sourceFormatDescriptions,
                targetFormatID: kAudioFormatLinearPCM
            )
            var pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: requestedSampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: pcmBitDepth,
                AVLinearPCMIsFloatKey: wantsFloat32,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            var readerPCMSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: requestedSampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: pcmBitDepth,
                AVLinearPCMIsFloatKey: wantsFloat32,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            if let channelLayoutData {
                pcmSettings[AVChannelLayoutKey] = channelLayoutData
                readerPCMSettings[AVChannelLayoutKey] = channelLayoutData
            }
            return (pcmSettings, readerPCMSettings)
        }

        let clampedAACRate = nearestSupportedCoreAudioAACSampleRate(for: requestedSampleRate)
        let rawBitRateBps: Int
        if let explicitKbps = outputSettings.audioBitRateKbps, explicitKbps > 0 {
            rawBitRateBps = min(explicitKbps, 2_000) * 1000
        } else {
            rawBitRateBps = recommendedIOSAutoAACBitRateBps(
                channels: channels,
                sourceIsLossless: sourceIsLossless,
                sourceEstimatedBitRateBps: sourceEstimatedBitRateBps
            )
        }
        let bitRateBps = clampedCoreAudioAACBitRateBps(
            requestedBps: rawBitRateBps,
            sampleRate: clampedAACRate,
            channelCount: channels
        )
        let channelLayoutData = makeAudioChannelLayoutData(
            channelCount: channels,
            sourceChannels: sourceChannels,
            sourceFormatDescriptions: sourceFormatDescriptions,
            targetFormatID: kAudioFormatMPEG4AAC
        )

        var writerSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: clampedAACRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: bitRateBps,
            AVEncoderAudioQualityKey: AVAudioQuality.max.rawValue
        ]
        var readerPCMSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: clampedAACRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        if let channelLayoutData {
            writerSettings[AVChannelLayoutKey] = channelLayoutData
            readerPCMSettings[AVChannelLayoutKey] = channelLayoutData
        }
        return (writerSettings, readerPCMSettings)
    }

    nonisolated static func recommendedIOSAutoAACBitRateBps(
        channels: Int,
        sourceIsLossless: Bool,
        sourceEstimatedBitRateBps: Double?
    ) -> Int {
        let defaultBps: Int
        if channels <= 1 {
            defaultBps = 192_000
        } else if channels <= 2 {
            defaultBps = 320_000
        } else {
            defaultBps = 512_000
        }
        guard !sourceIsLossless,
              let sourceEstimatedBitRateBps,
              sourceEstimatedBitRateBps.isFinite,
              sourceEstimatedBitRateBps > 0 else {
            return defaultBps
        }
        let lowThresholdBps: Double
        let floorBps: Double
        if channels <= 1 {
            lowThresholdBps = 96_000
            floorBps = 64_000
        } else if channels <= 2 {
            lowThresholdBps = 128_000
            floorBps = 96_000
        } else {
            lowThresholdBps = 64_000 * Double(channels)
            floorBps = 48_000 * Double(channels)
        }
        guard sourceEstimatedBitRateBps <= lowThresholdBps else {
            return defaultBps
        }
        let capped = Int(max(floorBps, (sourceEstimatedBitRateBps * 1.25).rounded()))
        return min(capped, defaultBps)
    }

    nonisolated static func resolvedLosslessSourceBitDepth(
        from asbd: AudioStreamBasicDescription
    ) -> Int {
        if asbd.mBitsPerChannel > 0 {
            return Int(asbd.mBitsPerChannel)
        }
        if asbd.mFormatID == kAudioFormatAppleLossless || asbd.mFormatID == kAudioFormatFLAC {
            switch asbd.mFormatFlags {
            case kAppleLosslessFormatFlag_16BitSourceData:
                return 16
            case kAppleLosslessFormatFlag_20BitSourceData, kAppleLosslessFormatFlag_24BitSourceData:
                return 24
            case kAppleLosslessFormatFlag_32BitSourceData:
                return 32
            default:
                return 24
            }
        }
        return 16
    }

    nonisolated private static let supportedCoreAudioAACSampleRates: [Double] = [
        8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000
    ]

    nonisolated static func nearestSupportedCoreAudioAACSampleRate(for requested: Double) -> Double {
        guard requested.isFinite, requested > 0 else { return 48_000 }
        return supportedCoreAudioAACSampleRates.min(by: { lhs, rhs in
            let lhsDelta = abs(lhs - requested)
            let rhsDelta = abs(rhs - requested)
            if lhsDelta == rhsDelta {
                return lhs > rhs
            }
            return lhsDelta < rhsDelta
        }) ?? 48_000
    }

    nonisolated private struct CoreAudioAACRange: Sendable {
        let minimum: Double
        let maximum: Double
    }

    nonisolated private struct CoreAudioEncoderCapabilityCacheState: Sendable {
        var aacBitRateRanges: [String: [CoreAudioAACRange]] = [:]
        var channelLayoutTags: [String: Set<AudioChannelLayoutTag>] = [:]
    }

    nonisolated private static let coreAudioCapabilityCache = Mutex(CoreAudioEncoderCapabilityCacheState())

    nonisolated private static func applicableCoreAudioAACBitRateRanges(
        sampleRate: Double,
        channelCount: Int
    ) -> [CoreAudioAACRange] {
        let cacheKey = "\(Int(sampleRate.rounded()))|\(channelCount)"
        if let cached = coreAudioCapabilityCache.withLock({ $0.aacBitRateRanges[cacheKey] }) {
            return cached
        }

        var inDesc = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(4 * channelCount),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(4 * channelCount),
            mChannelsPerFrame: UInt32(channelCount),
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var outDesc = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(channelCount),
            mBitsPerChannel: 0,
            mReserved: 0
        )

        var validRanges: [CoreAudioAACRange] = []
        var converter: AudioConverterRef?
        if AudioConverterNew(&inDesc, &outDesc, &converter) == noErr, let converter {
            defer { AudioConverterDispose(converter) }
            var size: UInt32 = 0
            if AudioConverterGetPropertyInfo(
                converter,
                kAudioConverterApplicableEncodeBitRates,
                &size,
                nil
            ) == noErr, size > 0 {
                let count = Int(size) / MemoryLayout<AudioValueRange>.size
                var ranges = [AudioValueRange](repeating: AudioValueRange(), count: count)
                if AudioConverterGetProperty(
                    converter,
                    kAudioConverterApplicableEncodeBitRates,
                    &size,
                    &ranges
                ) == noErr {
                    validRanges = ranges.compactMap {
                        guard $0.mMinimum.isFinite, $0.mMaximum.isFinite, $0.mMaximum > 0, $0.mMaximum <= 100_000_000 else {
                            return nil
                        }
                        return CoreAudioAACRange(minimum: $0.mMinimum, maximum: $0.mMaximum)
                    }
                }
            }
        }

        coreAudioCapabilityCache.withLock { state in
            if state.aacBitRateRanges.count >= 64 {
                state.aacBitRateRanges.removeAll(keepingCapacity: true)
            }
            state.aacBitRateRanges[cacheKey] = validRanges
        }
        return validRanges
    }

    nonisolated static func clampedCoreAudioAACBitRateBps(
        requestedBps: Int,
        sampleRate: Double,
        channelCount: Int
    ) -> Int {
        let safeSampleRate = (sampleRate.isFinite && sampleRate > 0) ? min(sampleRate, 1_000_000) : 48_000
        let safeChannels = max(1, min(channelCount, 8))
        let validRanges = applicableCoreAudioAACBitRateRanges(
            sampleRate: safeSampleRate,
            channelCount: safeChannels
        )
        if !validRanges.isEmpty {
            let target = Double(requestedBps)
            if validRanges.contains(where: { target >= $0.minimum && target <= $0.maximum }) {
                return requestedBps
            }
            var bestValue = validRanges[0].maximum
            var bestDistance = Double.greatestFiniteMagnitude
            for range in validRanges {
                let clamped = min(max(target, max(range.minimum, 8_000)), range.maximum)
                let distance = abs(clamped - target)
                if distance < bestDistance {
                    bestDistance = distance
                    bestValue = clamped
                }
            }
            if bestValue.isFinite {
                return max(8_000, Int(min(bestValue, 100_000_000).rounded()))
            }
        }

        // Conservative CoreAudio fallback ceilings per (sampleRate, channels).
        let maxPerChannelBps: Int
        switch Int(safeSampleRate.rounded()) {
        case ...8_000: maxPerChannelBps = 24_000
        case ...12_000: maxPerChannelBps = 32_000
        case ...16_000: maxPerChannelBps = 48_000
        case ...24_000: maxPerChannelBps = 64_000
        case ...32_000: maxPerChannelBps = 96_000
        default: maxPerChannelBps = safeChannels <= 1 ? 256_000 : 160_000
        }
        let maxTotalBps = max(24_000, maxPerChannelBps * safeChannels)
        return min(max(requestedBps, 8_000), maxTotalBps)
    }

    nonisolated private static func availableEncodeChannelLayoutTags(
        for formatID: AudioFormatID,
        channelCount: Int
    ) -> Set<AudioChannelLayoutTag> {
        let safeChannels = max(1, min(channelCount, 8))
        let cacheKey = "\(formatID)|\(safeChannels)"
        if let cached = coreAudioCapabilityCache.withLock({ $0.channelLayoutTags[cacheKey] }) {
            return cached
        }

        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: formatID,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 0,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(safeChannels),
            mBitsPerChannel: 0,
            mReserved: 0
        )
        var propertySize: UInt32 = 0
        let infoStatus = AudioFormatGetPropertyInfo(
            kAudioFormatProperty_AvailableEncodeChannelLayoutTags,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &asbd,
            &propertySize
        )
        var result: Set<AudioChannelLayoutTag> = []
        if infoStatus == noErr, propertySize > 0 {
            let count = Int(propertySize) / MemoryLayout<AudioChannelLayoutTag>.size
            var tags = [AudioChannelLayoutTag](repeating: 0, count: count)
            let getStatus = AudioFormatGetProperty(
                kAudioFormatProperty_AvailableEncodeChannelLayoutTags,
                UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
                &asbd,
                &propertySize,
                &tags
            )
            if getStatus == noErr {
                result = Set(tags.filter { Int($0 & 0xFFFF) == channelCount })
            }
        }

        coreAudioCapabilityCache.withLock { state in
            if state.channelLayoutTags.count >= 64 {
                state.channelLayoutTags.removeAll(keepingCapacity: true)
            }
            state.channelLayoutTags[cacheKey] = result
        }
        return result
    }

    nonisolated static func makeAudioChannelLayoutData(
        channelCount: Int,
        sourceChannels: Int,
        sourceFormatDescriptions: [CMFormatDescription],
        targetFormatID: AudioFormatID
    ) -> Data? {
        guard channelCount > 2 else { return nil }

        let supportedTags: Set<AudioChannelLayoutTag> = (targetFormatID == kAudioFormatLinearPCM)
            ? []
            : availableEncodeChannelLayoutTags(for: targetFormatID, channelCount: channelCount)

        if channelCount == sourceChannels,
           let desc = sourceFormatDescriptions.first {
            var layoutSize = 0
            if let layoutPointer = CMAudioFormatDescriptionGetChannelLayout(desc, sizeOut: &layoutSize),
               layoutSize >= MemoryLayout<AudioChannelLayout>.size {
                if targetFormatID == kAudioFormatLinearPCM {
                    return Data(bytes: layoutPointer, count: layoutSize)
                }
                let sourceTag = layoutPointer.pointee.mChannelLayoutTag
                if sourceTag != kAudioChannelLayoutTag_UseChannelDescriptions,
                   sourceTag != kAudioChannelLayoutTag_UseChannelBitmap,
                   supportedTags.contains(sourceTag) {
                    return Data(bytes: layoutPointer, count: layoutSize)
                }
            }
        }

        // MPEG/AAC canonical layout tags accepted by both CoreAudio AAC and ALAC encoders.
        let preferredTag: AudioChannelLayoutTag
        switch channelCount {
        case 3: preferredTag = kAudioChannelLayoutTag_MPEG_3_0_B
        case 4: preferredTag = kAudioChannelLayoutTag_MPEG_4_0_B
        case 5: preferredTag = kAudioChannelLayoutTag_MPEG_5_0_D
        case 6: preferredTag = kAudioChannelLayoutTag_MPEG_5_1_D
        case 7: preferredTag = kAudioChannelLayoutTag_AAC_6_1
        default: preferredTag = kAudioChannelLayoutTag_MPEG_7_1_B
        }

        let resolvedTag: AudioChannelLayoutTag
        if supportedTags.isEmpty || supportedTags.contains(preferredTag) {
            resolvedTag = preferredTag
        } else if let fallbackTag = supportedTags.sorted().first {
            resolvedTag = fallbackTag
        } else {
            resolvedTag = preferredTag
        }

        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = resolvedTag
        return Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
    }
}
#endif
