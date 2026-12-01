#if os(iOS)
import AudioToolbox
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import os
import Synchronization
import VideoToolbox

extension VideoConversionEngine {
    nonisolated static func attemptIOSNativeAVAssetTranscode(
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        inputDurationSeconds: Double?,
        preparedSourceContext: PreparedSourceContext?,
        includeAudio: Bool = true,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL? {
        guard let outputFileType = outputSettings.containerFormat.avFileType,
              !outputSettings.containerFormat.usesGIFPalettePipeline else {
            return nil
        }

        let isPureAutoSettings =
            outputSettings.videoCodecCandidates.isEmpty
            && outputSettings.resolution == nil
            && outputSettings.frameRate == nil
            && outputSettings.videoBitRateKbps == nil
            && (outputSettings.videoQuality == .best || outputSettings.videoQuality == .high)
            && outputSettings.audioCodecCandidates.isEmpty
            && outputSettings.audioChannels == nil
            && outputSettings.sampleRate == nil
            && outputSettings.audioBitRateKbps == nil

        let asset = AVURLAsset(url: inputURL)
        let tracks: [AVAssetTrack]
        let durationSeconds: Double?
        if let preparedSourceContext {
            guard preparedSourceContext.assetTrackProbe.isReadable,
                  preparedSourceContext.assetTrackProbe.hasVideoTrack else {
                return nil
            }
            let loadedSummary = try? await loadPlayableAssetSummary(asset)
            guard let loadedSummary else { return nil }
            tracks = loadedSummary.tracks
            durationSeconds = inputDurationSeconds ?? loadedSummary.durationSeconds
        } else {
            guard let loadedSummary = try? await loadPlayableAssetSummary(asset) else {
                return nil
            }
            tracks = loadedSummary.tracks
            durationSeconds = inputDurationSeconds ?? loadedSummary.durationSeconds
        }

        guard let videoTrack = tracks.first(where: { $0.mediaType == .video }) else {
            return nil
        }
        let audioTracks = (includeAudio && outputSettings.containerFormat.supportsAudioTrack)
            ? tracks.filter { $0.mediaType == .audio }
            : []

        try Task.checkCancellation()
        try OutputPathUtilities.removeFileIfExists(at: outputURL)

        let (naturalSize, preferredTransform, formatDescriptions, nominalFrameRate, estimatedDataRate) = try await videoTrack.load(
            .naturalSize,
            .preferredTransform,
            .formatDescriptions,
            .nominalFrameRate,
            .estimatedDataRate
        )
        guard naturalSize.width > 0, naturalSize.height > 0 else {
            return nil
        }

        // Only defer to FFmpeg lossless stream copy when the source video codec can actually be
        // remuxed into outputFileType without re-encoding (e.g., avoid falling back to FFmpeg-iOS
        // hardware re-encoding for HEVC -> M4V, ProRes -> MP4, or AV1 -> MOV/M4V).
        if isPureAutoSettings && canStreamCopyIOSVideo(formatDescriptions, to: outputFileType) {
            return nil
        }

        let sourceIsHDR = isHDRFormatDescriptions(formatDescriptions)
        let sourceIsTenBit = sourceIsHDR || isTenBitFormatDescriptions(formatDescriptions)
        let sourceHasAlpha = isAlphaFormatDescriptions(formatDescriptions)
        let sourceCodecTier = sourceVideoCodecTier(from: formatDescriptions)
        let sourceExceeds1080p = max(naturalSize.width, naturalSize.height) > 1920
        guard let videoCodecType = resolveIOSNativeVideoCodecType(
            for: outputSettings,
            outputFileType: outputFileType,
            sourceIsTenBitOrHDR: sourceIsTenBit,
            sourceHasAlpha: sourceHasAlpha,
            preferModernHEVC: sourceCodecTier != .h264OrLegacy || sourceExceeds1080p
        ) else {
            return nil
        }

        guard canHandleIOSNativeAudioSettings(
            outputSettings,
            outputFileType: outputFileType
        ) else {
            return nil
        }

        let preservesHDR = sourceIsHDR && videoCodecType == .hevc
        let preservesTenBit = sourceIsTenBit && videoCodecType == .hevc
        let needsHDRToSDRToneMap = sourceIsHDR && !preservesHDR
        let targetFPS = outputSettings.frameRate.flatMap { $0 > 0 ? $0 : nil }
        let sourceFPS: Double? = nominalFrameRate > 0 ? Double(nominalFrameRate) : nil
        let effectiveFPS = Double(targetFPS ?? 0) > 0
            ? Double(targetFPS!)
            : (sourceFPS ?? 30.0)
        let usesVideoComposition = targetFPS != nil || needsHDRToSDRToneMap

        let orientedSize = computeOrientedSize(
            naturalSize: naturalSize,
            preferredTransform: preferredTransform
        )
        let renderBasisSize = usesVideoComposition ? orientedSize : naturalSize
        let encodedDimensions = computeEncodedDimensions(
            sourceSize: renderBasisSize,
            targetResolution: outputSettings.resolution
        )

        let videoOutputSettings = makeIOSVideoWriterSettings(
            codecType: videoCodecType,
            width: encodedDimensions.width,
            height: encodedDimensions.height,
            effectiveFPS: effectiveFPS,
            outputSettings: outputSettings,
            preservesHDR: preservesHDR,
            preservesTenBit: preservesTenBit,
            sourceFormatDescriptions: formatDescriptions,
            sourceWidth: Int(renderBasisSize.width.rounded()),
            sourceHeight: Int(renderBasisSize.height.rounded()),
            sourceFPS: sourceFPS,
            sourceBitRateBps: estimatedDataRate > 0 ? Double(estimatedDataRate) : nil,
            sourceCodecTier: sourceCodecTier
        )

        struct PreparedAudioTrackConfig {
            let track: AVAssetTrack
            let formatDescriptions: [CMFormatDescription]
            let usesPassthrough: Bool
            let writerConfig: (writerSettings: [String: Any], readerPCMSettings: [String: Any])?
        }

        var preparedAudioTracks: [PreparedAudioTrackConfig] = []
        for audioTrack in audioTracks {
            let formatDescriptions = (try? await audioTrack.load(.formatDescriptions)) ?? []
            let usesPassthrough = canPassthroughIOSAudio(
                outputSettings: outputSettings,
                outputFileType: outputFileType,
                sourceFormatDescriptions: formatDescriptions
            )
            let writerConfig = usesPassthrough
                ? nil
                : makeIOSAudioWriterSettings(
                    outputSettings: outputSettings,
                    outputFileType: outputFileType,
                    sourceFormatDescriptions: formatDescriptions
                )
            preparedAudioTracks.append(PreparedAudioTrackConfig(
                track: audioTrack,
                formatDescriptions: formatDescriptions,
                usesPassthrough: usesPassthrough,
                writerConfig: writerConfig
            ))
        }

        var sessionStartTime = (try? await videoTrack.load(.timeRange).start) ?? .zero
        if !sessionStartTime.isValid || sessionStartTime.isIndefinite || sessionStartTime < .zero {
            sessionStartTime = .zero
        }
        for audioTrack in audioTracks {
            if let audioStart = try? await audioTrack.load(.timeRange).start,
               audioStart.isValid, !audioStart.isIndefinite, audioStart >= .zero,
               audioStart < sessionStartTime {
                sessionStartTime = audioStart
            }
        }

        let reader: AVAssetReader
        let writer: AVAssetWriter
        do {
            reader = try AVAssetReader(asset: asset)
            writer = try AVAssetWriter(outputURL: outputURL, fileType: outputFileType)
        } catch {
            return nil
        }
        writer.shouldOptimizeForNetworkUse = outputSettings.containerFormat.supportsFastStart
        let preservedMetadata = await loadPreservedMetadata(from: asset, for: outputFileType)
        if !preservedMetadata.isEmpty {
            writer.metadata = preservedMetadata
        }

        let readerPixelFormat: OSType
        if videoCodecType == .proRes4444 && sourceHasAlpha {
            readerPixelFormat = kCVPixelFormatType_32BGRA
        } else if preservesTenBit {
            readerPixelFormat = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        } else {
            readerPixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
        let readerVideoSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: readerPixelFormat
        ]

        let videoReaderOutput: AVAssetReaderOutput
        if usesVideoComposition {
            let composition = AVMutableVideoComposition()
            let compositionFPS = targetFPS ?? max(1, Int(effectiveFPS.rounded()))
            composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(compositionFPS))
            composition.renderSize = CGSize(
                width: encodedDimensions.width,
                height: encodedDimensions.height
            )
            if needsHDRToSDRToneMap {
                composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
                composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
                composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
            }

            let instruction = AVMutableVideoCompositionInstruction()
            let fullDuration = (try? await asset.load(.duration)) ?? CMTime(
                seconds: max(durationSeconds ?? 1, 0.1),
                preferredTimescale: 600
            )
            instruction.timeRange = CMTimeRange(start: .zero, duration: fullDuration)

            let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
            let normalizedTransform = makeNormalizedCompositionTransform(
                naturalSize: naturalSize,
                preferredTransform: preferredTransform,
                targetRenderSize: composition.renderSize
            )
            layerInstruction.setTransform(normalizedTransform, at: .zero)
            instruction.layerInstructions = [layerInstruction]
            composition.instructions = [instruction]

            let compOutput = AVAssetReaderVideoCompositionOutput(
                videoTracks: [videoTrack],
                videoSettings: readerVideoSettings
            )
            compOutput.videoComposition = composition
            compOutput.alwaysCopiesSampleData = false
            videoReaderOutput = compOutput
        } else {
            let trackOutput = AVAssetReaderTrackOutput(
                track: videoTrack,
                outputSettings: readerVideoSettings
            )
            trackOutput.alwaysCopiesSampleData = false
            videoReaderOutput = trackOutput
        }

        guard reader.canAdd(videoReaderOutput) else { return nil }
        reader.add(videoReaderOutput)

        let videoWriterInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: videoOutputSettings
        )
        videoWriterInput.expectsMediaDataInRealTime = false
        videoWriterInput.transform = usesVideoComposition ? .identity : preferredTransform
        if nominalFrameRate.isFinite, nominalFrameRate > 0 {
            let clampedFPS = min(nominalFrameRate.rounded(), 10_000)
            videoWriterInput.mediaTimeScale = CMTimeScale(max(600, Int32(clampedFPS) * 100))
        }
        guard writer.canAdd(videoWriterInput) else { return nil }
        writer.add(videoWriterInput)

        var audioTrackPairs: [(output: AVAssetReaderTrackOutput, input: AVAssetWriterInput)] = []
        for audioConfig in preparedAudioTracks {
            if audioConfig.usesPassthrough {
                // Bit-for-bit audio passthrough preserves original quality, sample rate, and surround channels.
                let aOutput = AVAssetReaderTrackOutput(track: audioConfig.track, outputSettings: nil)
                aOutput.alwaysCopiesSampleData = false
                let aInput = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: nil,
                    sourceFormatHint: audioConfig.formatDescriptions.first
                )
                aInput.expectsMediaDataInRealTime = false

                if reader.canAdd(aOutput) && writer.canAdd(aInput) {
                    reader.add(aOutput)
                    writer.add(aInput)
                    audioTrackPairs.append((aOutput, aInput))
                }
            } else if let audioWriterConfig = audioConfig.writerConfig {
                let aOutput = AVAssetReaderTrackOutput(
                    track: audioConfig.track,
                    outputSettings: audioWriterConfig.readerPCMSettings
                )
                aOutput.alwaysCopiesSampleData = false
                let aInput = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: audioWriterConfig.writerSettings
                )
                aInput.expectsMediaDataInRealTime = false

                if reader.canAdd(aOutput) && writer.canAdd(aInput) {
                    reader.add(aOutput)
                    writer.add(aInput)
                    audioTrackPairs.append((aOutput, aInput))
                }
            }
        }

        try Task.checkCancellation()
        await onProgress(0)
        let token = PerformanceSignpost.begin("VideoEncode", message: "AVAssetWriter:\(videoCodecType.rawValue)")

        let (progressStream, progressContinuation) = AsyncStream<Double>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        let progressConsumer = Task {
            for await value in progressStream {
                if Task.isCancelled { break }
                await onProgress(value)
            }
        }

        let sessionBox = IOSAVTranscodeSessionBox(
            reader: reader,
            writer: writer,
            videoOutput: videoReaderOutput,
            videoInput: videoWriterInput,
            audioTracks: audioTrackPairs,
            sessionStartTime: sessionStartTime,
            durationSeconds: durationSeconds,
            progressContinuation: progressContinuation
        )

        do {
            try await withTaskCancellationHandler {
                try await sessionBox.run()
            } onCancel: {
                sessionBox.cancel()
            }

            progressContinuation.finish()
            await progressConsumer.value
            PerformanceSignpost.end("VideoEncode", token: token, message: "AVAssetWriter")
            await onProgress(1)
            return outputURL
        } catch {
            progressContinuation.finish()
            progressConsumer.cancel()
            await progressConsumer.value
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            PerformanceSignpost.end(
                "VideoEncode",
                token: token,
                message: (error is CancellationError || Task.isCancelled) ? "cancelled" : "failed"
            )
            try rethrowIfExportCancelled(error)
            let nsError = error as NSError
            let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.deferare.MyConverter", category: "VideoConversion")
            logger.error("iOS AVAssetWriter(\(videoCodecType.rawValue, privacy: .public)) failed [\(nsError.domain, privacy: .public):\(nsError.code)]: \(nsError.localizedDescription, privacy: .public)")
            throw ConversionError.exportFailed(underlying: error, preset: "AVAssetWriter(\(videoCodecType.rawValue))")
        }
    }

    nonisolated static func transcodeIOSAV1SourceToIntermediateHEVC(
        inputURL: URL,
        outputSettings: VideoOutputSettings,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL? {
        try await transcodeIOSIntermediateMOV(
            inputURL: inputURL,
            videoCodecCandidate: "hevc_videotoolbox",
            useHEVCTag: true,
            resolution: outputSettings.resolution,
            frameRate: outputSettings.frameRate,
            inputDurationSeconds: inputDurationSeconds,
            onProgress: onProgress
        )
    }

    nonisolated static func transcodeIOSHDRSourceToIntermediateSDR(
        inputURL: URL,
        outputSettings: VideoOutputSettings,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL? {
        try await transcodeIOSIntermediateMOV(
            inputURL: inputURL,
            videoCodecCandidate: "h264_videotoolbox",
            useHEVCTag: false,
            resolution: outputSettings.resolution,
            frameRate: nil,
            inputDurationSeconds: inputDurationSeconds,
            onProgress: onProgress
        )
    }

    nonisolated private static func transcodeIOSIntermediateMOV(
        inputURL: URL,
        videoCodecCandidate: String,
        useHEVCTag: Bool,
        resolution: (width: Int, height: Int)?,
        frameRate: Int?,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL? {
        let intermediateURL = OutputPathUtilities.temporaryOutputURL(
            for: inputURL,
            fileExtension: "mov"
        )
        let movFormat = VideoFormatOption.avFoundationDefaultFormats.first(where: { $0.avFileType == .mov })
            ?? VideoFormatOption.fromFFmpegExtension("mov", muxer: "mov")
        let intermediateSettings = VideoOutputSettings(
            containerFormat: movFormat,
            videoCodecCandidates: [videoCodecCandidate],
            prefersStreamCopy: false,
            useHEVCTag: useHEVCTag,
            resolution: resolution,
            frameRate: frameRate,
            gifPlaybackSpeed: nil,
            videoQuality: .best,
            videoBitRateKbps: nil,
            audioCodecCandidates: [],
            audioChannels: nil,
            sampleRate: nil,
            audioBitRateKbps: nil
        )

        do {
            return try await attemptIOSNativeAVAssetTranscode(
                inputURL: inputURL,
                outputURL: intermediateURL,
                outputSettings: intermediateSettings,
                inputDurationSeconds: inputDurationSeconds,
                preparedSourceContext: nil,
                includeAudio: false,
                onProgress: onProgress
            )
        } catch {
            try? OutputPathUtilities.removeFileIfExists(at: intermediateURL)
            try rethrowIfExportCancelled(error)
            let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.deferare.MyConverter", category: "VideoConversion")
            logger.error("iOS intermediate AVFoundation transcode failed (\(videoCodecCandidate, privacy: .public)): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    nonisolated private static func canStreamCopyIOSVideo(
        _ descriptions: [CMFormatDescription],
        to outputFileType: AVFileType
    ) -> Bool {
        guard let first = descriptions.first else { return false }
        let subType = CMFormatDescriptionGetMediaSubType(first)
        switch outputFileType {
        case .mp4:
            // Exclude VP9 from MP4 stream copy to match FFmpegVideoEncodingSupport.canStreamCopyVideo.
            return subType == kCMVideoCodecType_H264
                || subType == kCMVideoCodecType_HEVC
                || subType == kCMVideoCodecType_AV1
                || subType == kCMVideoCodecType_MPEG4Video
        case .mov:
            return subType == kCMVideoCodecType_H264
                || subType == kCMVideoCodecType_HEVC
                || subType == kCMVideoCodecType_AppleProRes422
                || subType == kCMVideoCodecType_AppleProRes422HQ
                || subType == kCMVideoCodecType_AppleProRes422LT
                || subType == kCMVideoCodecType_AppleProRes422Proxy
                || subType == kCMVideoCodecType_AppleProRes4444
                || subType == kCMVideoCodecType_MPEG4Video
        case .m4v:
            return subType == kCMVideoCodecType_H264
                || subType == kCMVideoCodecType_MPEG4Video
        default:
            return false
        }
    }

    nonisolated private static func resolveIOSNativeVideoCodecType(
        for settings: VideoOutputSettings,
        outputFileType: AVFileType,
        sourceIsTenBitOrHDR: Bool,
        sourceHasAlpha: Bool = false,
        preferModernHEVC: Bool = false
    ) -> AVVideoCodecType? {
        if settings.videoCodecCandidates.isEmpty {
            if sourceHasAlpha && outputFileType == .mov && supportsIOSHardwareProResEncoding() {
                return .proRes4444
            }
            // Prefer HEVC automatically for 10-bit/HDR, HEVC/AV1/VP9, or >1080p sources when the container supports HEVC.
            if (sourceIsTenBitOrHDR || preferModernHEVC) && (outputFileType == .mp4 || outputFileType == .mov) {
                return .hevc
            }
            return .h264
        }

        for candidate in settings.videoCodecCandidates {
            switch candidate.lowercased() {
            case "hevc_videotoolbox":
                guard outputFileType != .m4v else { continue }
                return .hevc
            case "h264_videotoolbox":
                return .h264
            case "prores_videotoolbox":
                guard outputFileType == .mov else { continue }
                if sourceHasAlpha {
                    return .proRes4444
                }
                switch settings.videoQuality {
                case .best: return .proRes422HQ
                case .high, .balanced: return .proRes422
                case .compact: return .proRes422LT
                }
            default:
                continue
            }
        }
        return nil
    }

    nonisolated private static func canPassthroughIOSAudio(
        outputSettings: VideoOutputSettings,
        outputFileType: AVFileType,
        sourceFormatDescriptions: [CMFormatDescription]
    ) -> Bool {
        guard outputSettings.audioCodecCandidates.isEmpty,
              outputSettings.audioChannels == nil,
              outputSettings.sampleRate == nil,
              outputSettings.audioBitRateKbps == nil,
              let desc = sourceFormatDescriptions.first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee else {
            return false
        }

        switch asbd.mFormatID {
        case kAudioFormatMPEG4AAC, kAudioFormatAppleLossless:
            return outputFileType == .mp4 || outputFileType == .mov || outputFileType == .m4v
        case kAudioFormatLinearPCM:
            return outputFileType == .mov
        default:
            return false
        }
    }

    nonisolated private static func canHandleIOSNativeAudioSettings(
        _ settings: VideoOutputSettings,
        outputFileType: AVFileType
    ) -> Bool {
        guard settings.containerFormat.supportsAudioTrack else { return true }
        if settings.audioCodecCandidates.isEmpty { return true }

        return settings.audioCodecCandidates.contains { candidate in
            let lower = candidate.lowercased()
            if lower == "aac_at" || lower == "aac" { return true }
            if lower == "alac" { return true }
            if lower.hasPrefix("pcm_") && outputFileType == .mov { return true }
            return false
        }
    }

    nonisolated private static func loadPreservedMetadata(
        from asset: AVURLAsset,
        for outputFileType: AVFileType
    ) async -> [AVMetadataItem] {
        let allowedCommonKeys: Set<AVMetadataKey> = [
            .commonKeyCreationDate,
            .commonKeyLocation,
            .commonKeyMake,
            .commonKeyModel,
            .commonKeySoftware,
            .commonKeyTitle,
            .commonKeyDescription,
            .commonKeyArtist,
            .commonKeyAuthor,
            .commonKeyCopyrights
        ]
        let allowedIdentifiers: Set<AVMetadataIdentifier> = [
            .quickTimeMetadataCreationDate,
            .quickTimeMetadataLocationISO6709,
            .quickTimeMetadataMake,
            .quickTimeMetadataModel,
            .quickTimeMetadataSoftware,
            .quickTimeUserDataCreationDate,
            .quickTimeUserDataLocationISO6709
        ]

        let loadedMetadata = (try? await asset.load(.metadata)) ?? []
        let loadedCreationDate = try? await asset.load(.creationDate)

        var preserved: [AVMetadataItem] = []
        var seenIdentifiers: Set<AVMetadataIdentifier> = []
        var hasCreationDate = false

        for item in loadedMetadata {
            if item.keySpace == .id3 {
                continue
            }
            if outputFileType != .mov, item.keySpace == .quickTimeUserData {
                continue
            }
            let matchesCommonKey = item.commonKey.map { allowedCommonKeys.contains($0) } ?? false
            let matchesIdentifier = item.identifier.map { allowedIdentifiers.contains($0) } ?? false
            guard matchesCommonKey || matchesIdentifier else {
                continue
            }
            if let identifier = item.identifier {
                guard seenIdentifiers.insert(identifier).inserted else {
                    continue
                }
            }
            if item.commonKey == .commonKeyCreationDate
                || item.identifier == .quickTimeMetadataCreationDate
                || item.identifier == .quickTimeUserDataCreationDate {
                hasCreationDate = true
            }
            preserved.append(item)
        }

        if !hasCreationDate, let loadedCreationDate {
            preserved.append(loadedCreationDate)
        }

        return preserved
    }

    nonisolated private static func isHDRFormatDescriptions(_ descriptions: [CMFormatDescription]) -> Bool {
        for desc in descriptions {
            guard let extensions = CMFormatDescriptionGetExtensions(desc) as? [String: Any] else { continue }
            if let transfer = extensions[kCVImageBufferTransferFunctionKey as String] as? String {
                if transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
                    || transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
                    || transfer == (kCVImageBufferTransferFunction_SMPTE_ST_428_1 as String) {
                    return true
                }
            }
        }
        return false
    }

    nonisolated private static func isTenBitFormatDescriptions(_ descriptions: [CMFormatDescription]) -> Bool {
        for desc in descriptions {
            let subType = CMFormatDescriptionGetMediaSubType(desc)
            if subType == kCMVideoCodecType_AppleProRes422
                || subType == kCMVideoCodecType_AppleProRes422HQ
                || subType == kCMVideoCodecType_AppleProRes422LT
                || subType == kCMVideoCodecType_AppleProRes422Proxy
                || subType == kCMVideoCodecType_AppleProRes4444 {
                return true
            }
            if let extensions = CMFormatDescriptionGetExtensions(desc) as? [String: Any],
               let bitsPerComponent = extensions[kCMFormatDescriptionExtension_BitsPerComponent as String] as? Int,
               bitsPerComponent >= 10 {
                return true
            }
        }
        return false
    }

    nonisolated private static func isAlphaFormatDescriptions(_ descriptions: [CMFormatDescription]) -> Bool {
        for desc in descriptions {
            let subType = CMFormatDescriptionGetMediaSubType(desc)
            if subType == kCMVideoCodecType_AppleProRes4444
                || subType == kCMVideoCodecType_AppleProRes4444XQ {
                return true
            }
            if let extensions = CMFormatDescriptionGetExtensions(desc) as? [String: Any] {
                if let depth = extensions[kCMFormatDescriptionExtension_Depth as String] as? NSNumber,
                   depth.intValue == 32 {
                    return true
                }
                if let hasAlpha = extensions["ContainsAlphaChannel"] as? Bool, hasAlpha {
                    return true
                }
            }
        }
        return false
    }

    nonisolated private static func computeOrientedSize(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform
    ) -> CGSize {
        let transformed = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        return CGSize(width: abs(transformed.width), height: abs(transformed.height))
    }

    nonisolated static func anyVideoExceeds4K(urls: [URL]) async -> Bool {
        for url in urls {
            let didStartAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didStartAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            let asset = AVURLAsset(url: url)
            guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
                  let (naturalSize, preferredTransform) = try? await videoTrack.load(.naturalSize, .preferredTransform) else {
                continue
            }
            let oriented = computeOrientedSize(naturalSize: naturalSize, preferredTransform: preferredTransform)
            let width = Int(oriented.width.rounded())
            let height = Int(oriented.height.rounded())
            if max(width, height) > 3840 || min(width, height) > 2160 {
                return true
            }
        }
        return false
    }

    nonisolated private static let proResHardwareEncodeSupportCache = Mutex<Bool?>(nil)

    nonisolated static func supportsIOSHardwareAV1Decoding() -> Bool {
        VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
    }

    nonisolated static func supportsIOSHardwareProResEncoding() -> Bool {
        if let cached = proResHardwareEncodeSupportCache.withLock({ $0 }) {
            return cached
        }
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil,
            width: 1920,
            height: 1080,
            codecType: kCMVideoCodecType_AppleProRes422,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &session
        )
        let supported: Bool
        if status == noErr, let session {
            supported = VTCompressionSessionPrepareToEncodeFrames(session) == noErr
            VTCompressionSessionInvalidate(session)
        } else {
            supported = false
        }
        proResHardwareEncodeSupportCache.withLock { $0 = supported }
        return supported
    }

    nonisolated static func anyVideoRequires4KDownscaleForIOSHardwareEncoder(
        urls: [URL],
        outputSettings: VideoOutputSettings
    ) async -> Bool {
        guard outputSettings.resolution == nil else {
            return false
        }

        let outputFileType = outputSettings.containerFormat.avFileType
        let isPureAutoSettings =
            outputSettings.videoCodecCandidates.isEmpty
            && outputSettings.frameRate == nil
            && outputSettings.videoBitRateKbps == nil
            && (outputSettings.videoQuality == .best || outputSettings.videoQuality == .high)
            && outputSettings.audioCodecCandidates.isEmpty
            && outputSettings.audioChannels == nil
            && outputSettings.sampleRate == nil
            && outputSettings.audioBitRateKbps == nil

        for url in urls {
            let didStartAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didStartAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            let asset = AVURLAsset(url: url)
            guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
                  let (naturalSize, preferredTransform, formatDescriptions, nominalFrameRate) = try? await videoTrack.load(
                      .naturalSize,
                      .preferredTransform,
                      .formatDescriptions,
                      .nominalFrameRate
                  ) else {
                continue
            }

            // Pure Auto lossless stream copy does not invoke the hardware encoder.
            if let outputFileType, isPureAutoSettings, canStreamCopyIOSVideo(formatDescriptions, to: outputFileType) {
                continue
            }

            let oriented = computeOrientedSize(naturalSize: naturalSize, preferredTransform: preferredTransform)
            let width = max(2, (Int(oriented.width.rounded()) / 2) * 2)
            let height = max(2, (Int(oriented.height.rounded()) / 2) * 2)

            // Only probe VideoToolbox when the source actually exceeds 4K UHD.
            guard max(width, height) > 3840 || min(width, height) > 2160 else {
                continue
            }

            let sourceIsHDR = isHDRFormatDescriptions(formatDescriptions)
            let sourceIsTenBitOrHDR = sourceIsHDR || isTenBitFormatDescriptions(formatDescriptions)
            let sourceIsAV1 = formatDescriptions.first.map {
                CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_AV1
            } ?? false

            let videoCodecType: AVVideoCodecType
            if outputSettings.containerFormat.usesGIFPalettePipeline {
                guard sourceIsHDR else { continue }
                videoCodecType = .h264
            } else if let outputFileType {
                let sourceCodecTier = sourceVideoCodecTier(from: formatDescriptions)
                guard let resolved = resolveIOSNativeVideoCodecType(
                    for: outputSettings,
                    outputFileType: outputFileType,
                    sourceIsTenBitOrHDR: sourceIsTenBitOrHDR,
                    preferModernHEVC: sourceCodecTier != .h264OrLegacy || max(width, height) > 1920
                ), resolved == .h264 || resolved == .hevc else {
                    continue
                }
                videoCodecType = resolved
            } else if sourceIsAV1 {
                // Non-AVFoundation containers (MKV/WebM/AVI/etc.) transcode AV1 via intermediate HEVC MOV.
                videoCodecType = .hevc
            } else {
                continue
            }

            let preservesTenBit = sourceIsTenBitOrHDR && videoCodecType == .hevc
            let effectiveFPS = Double(outputSettings.frameRate ?? 0) > 0
                ? Double(outputSettings.frameRate!)
                : (nominalFrameRate > 0 ? Double(nominalFrameRate) : 30.0)
            if !supportsIOSHardwareEncoding(
                width: width,
                height: height,
                fps: effectiveFPS,
                codecType: videoCodecType,
                tenBit: preservesTenBit
            ) {
                return true
            }
        }
        return false
    }

    nonisolated private static func supportsIOSHardwareEncoding(
        width: Int,
        height: Int,
        fps: Double,
        codecType: AVVideoCodecType,
        tenBit: Bool
    ) -> Bool {
        let cmCodecType: CMVideoCodecType
        let profileLevel: CFString
        switch codecType {
        case .hevc:
            cmCodecType = kCMVideoCodecType_HEVC
            profileLevel = tenBit ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel
        case .h264:
            cmCodecType = kCMVideoCodecType_H264
            profileLevel = kVTProfileLevel_H264_High_AutoLevel
        default:
            return true
        }

        var session: VTCompressionSession?
        let createStatus = VTCompressionSessionCreate(
            allocator: nil,
            width: Int32(width),
            height: Int32(height),
            codecType: cmCodecType,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &session
        )
        guard createStatus == noErr, let session else {
            return false
        }
        defer {
            VTCompressionSessionInvalidate(session)
        }

        let profileStatus = VTSessionSetProperty(
            session,
            key: kVTCompressionPropertyKey_ProfileLevel,
            value: profileLevel
        )
        guard profileStatus == noErr else {
            return false
        }

        let expectedFPS = NSNumber(value: max(1, Int(fps.rounded())))
        _ = VTSessionSetProperty(
            session,
            key: kVTCompressionPropertyKey_ExpectedFrameRate,
            value: expectedFPS
        )
        _ = VTSessionSetProperty(
            session,
            key: kVTCompressionPropertyKey_AllowFrameReordering,
            value: kCFBooleanTrue
        )

        guard VTCompressionSessionPrepareToEncodeFrames(session) == noErr else {
            return false
        }

        let pixelFormat: OSType = tenBit
            ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        var pixelBuffer: CVPixelBuffer?
        let bufferStatus = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            pixelFormat,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
            &pixelBuffer
        )
        guard bufferStatus == kCVReturnSuccess, let pixelBuffer else {
            return false
        }

        let callbackStatus = Mutex<OSStatus>(noErr)
        let encodeStatus = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: .zero,
            duration: CMTime(value: 1, timescale: CMTimeScale(max(1, Int32(fps.rounded())))),
            frameProperties: nil,
            infoFlagsOut: nil
        ) { status, _, _ in
            if status != noErr {
                callbackStatus.withLock { $0 = status }
            }
        }
        guard encodeStatus == noErr else {
            return false
        }

        let completeStatus = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        return completeStatus == noErr && callbackStatus.withLock { $0 == noErr }
    }

    nonisolated private static func computeEncodedDimensions(
        sourceSize: CGSize,
        targetResolution: (width: Int, height: Int)?
    ) -> (width: Int, height: Int) {
        let srcW = max(2, Int(sourceSize.width.rounded()))
        let srcH = max(2, Int(sourceSize.height.rounded()))

        if let targetResolution, targetResolution.width > 0, targetResolution.height > 0 {
            return FFmpegVideoEncodingSupport.computeEvenPortraitAwareDimensions(
                sourceWidth: srcW,
                sourceHeight: srcH,
                maxDimensions: targetResolution
            )
        }

        return (max(2, (srcW / 2) * 2), max(2, (srcH / 2) * 2))
    }

    nonisolated private static func makeNormalizedCompositionTransform(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        targetRenderSize: CGSize
    ) -> CGAffineTransform {
        let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let originFix = CGAffineTransform(
            translationX: -transformedRect.origin.x,
            y: -transformedRect.origin.y
        )
        let oriented = preferredTransform.concatenating(originFix)
        let orientedW = max(1, abs(transformedRect.width))
        let orientedH = max(1, abs(transformedRect.height))
        let scaleX = targetRenderSize.width / orientedW
        let scaleY = targetRenderSize.height / orientedH
        return oriented.concatenating(CGAffineTransform(scaleX: scaleX, y: scaleY))
    }

    nonisolated private static func sourceVideoCodecTier(
        from descriptions: [CMFormatDescription]
    ) -> FFmpegVideoEncodingSupport.SourceVideoCodecTier {
        guard let first = descriptions.first else { return .h264OrLegacy }
        switch CMFormatDescriptionGetMediaSubType(first) {
        case kCMVideoCodecType_AV1:
            return .av1
        case kCMVideoCodecType_HEVC, kCMVideoCodecType_VP9:
            return .hevcOrVP9
        default:
            return .h264OrLegacy
        }
    }

    nonisolated private static func makeIOSVideoWriterSettings(
        codecType: AVVideoCodecType,
        width: Int,
        height: Int,
        effectiveFPS: Double,
        outputSettings: VideoOutputSettings,
        preservesHDR: Bool,
        preservesTenBit: Bool,
        sourceFormatDescriptions: [CMFormatDescription],
        sourceWidth: Int?,
        sourceHeight: Int?,
        sourceFPS: Double?,
        sourceBitRateBps: Double?,
        sourceCodecTier: FFmpegVideoEncodingSupport.SourceVideoCodecTier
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

        if !isProRes {
            var compression: [String: Any] = [
                AVVideoAllowFrameReorderingKey: true,
                AVVideoExpectedSourceFrameRateKey: max(1, Int(effectiveFPS.rounded()))
            ]
            if let explicitKbps = outputSettings.videoBitRateKbps, explicitKbps > 0 {
                let clampedKbps = min(explicitKbps, 2_000_000)
                compression[AVVideoAverageBitRateKey] = clampedKbps * 1000
            } else {
                let kbps = FFmpegVideoEncodingSupport.recommendedIOSHardwareBitRateKbps(
                    isHEVC: codecType == .hevc,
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
            }
            settings[AVVideoCompressionPropertiesKey] = compression
        }

        if preservesHDR {
            var colorProps: [String: Any] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
            ]
            if let desc = sourceFormatDescriptions.first,
               let ext = CMFormatDescriptionGetExtensions(desc) as? [String: Any] {
                if let primaries = ext[kCVImageBufferColorPrimariesKey as String] as? String {
                    colorProps[AVVideoColorPrimariesKey] = primaries
                }
                if let transfer = ext[kCVImageBufferTransferFunctionKey as String] as? String {
                    colorProps[AVVideoTransferFunctionKey] = transfer
                }
                if let matrix = ext[kCVImageBufferYCbCrMatrixKey as String] as? String {
                    colorProps[AVVideoYCbCrMatrixKey] = matrix
                }
            }
            settings[AVVideoColorPropertiesKey] = colorProps
        }

        return settings
    }

    nonisolated private static func makeIOSAudioWriterSettings(
        outputSettings: VideoOutputSettings,
        outputFileType: AVFileType,
        sourceFormatDescriptions: [CMFormatDescription]
    ) -> (writerSettings: [String: Any], readerPCMSettings: [String: Any]) {
        var sourceSampleRate: Double = 48_000
        var sourceChannels: Int = 2
        var sourceBitDepth: Int = 16
        var sourceIsFloat = false
        var sourceIsLossless = false
        if let desc = sourceFormatDescriptions.first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
            if asbd.mSampleRate > 0 {
                sourceSampleRate = asbd.mSampleRate
            }
            if asbd.mChannelsPerFrame > 0 {
                sourceChannels = Int(asbd.mChannelsPerFrame)
            }
            if asbd.mBitsPerChannel > 0 {
                sourceBitDepth = Int(asbd.mBitsPerChannel)
            }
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
            let wantsFloat32 = candidates.contains(where: { $0.hasPrefix("pcm_f32") || $0.hasPrefix("pcm_f64") })
                || (sourceIsFloat && sourceBitDepth >= 32)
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
        } else if channels <= 1 {
            rawBitRateBps = 192_000
        } else if channels <= 2 {
            rawBitRateBps = 320_000
        } else {
            rawBitRateBps = 512_000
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
            AVEncoderBitRateKey: bitRateBps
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

    nonisolated private static let supportedCoreAudioAACSampleRates: [Double] = [
        8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000
    ]

    nonisolated private static func nearestSupportedCoreAudioAACSampleRate(for requested: Double) -> Double {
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

    nonisolated private static func clampedCoreAudioAACBitRateBps(
        requestedBps: Int,
        sampleRate: Double,
        channelCount: Int
    ) -> Int {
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
                    let validRanges = ranges.filter { $0.mMaximum > 0 }
                    if !validRanges.isEmpty {
                        let target = Double(requestedBps)
                        if validRanges.contains(where: { target >= $0.mMinimum && target <= $0.mMaximum }) {
                            return requestedBps
                        }
                        var bestValue = validRanges[0].mMaximum
                        var bestDistance = Double.greatestFiniteMagnitude
                        for range in validRanges {
                            let clamped = min(max(target, max(range.mMinimum, 8_000)), range.mMaximum)
                            let distance = abs(clamped - target)
                            if distance < bestDistance {
                                bestDistance = distance
                                bestValue = clamped
                            }
                        }
                        return max(8_000, Int(bestValue.rounded()))
                    }
                }
            }
        }

        // Conservative CoreAudio fallback ceilings per (sampleRate, channels).
        let maxPerChannelBps: Int
        switch Int(sampleRate.rounded()) {
        case ...8_000: maxPerChannelBps = 24_000
        case ...12_000: maxPerChannelBps = 32_000
        case ...16_000: maxPerChannelBps = 48_000
        case ...24_000: maxPerChannelBps = 64_000
        case ...32_000: maxPerChannelBps = 96_000
        default: maxPerChannelBps = channelCount <= 1 ? 256_000 : 160_000
        }
        let maxTotalBps = max(24_000, maxPerChannelBps * channelCount)
        return min(max(requestedBps, 8_000), maxTotalBps)
    }

    nonisolated private static func availableEncodeChannelLayoutTags(
        for formatID: AudioFormatID,
        channelCount: Int
    ) -> Set<AudioChannelLayoutTag> {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: formatID,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 0,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(channelCount),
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
        guard infoStatus == noErr, propertySize > 0 else { return [] }
        let count = Int(propertySize) / MemoryLayout<AudioChannelLayoutTag>.size
        var tags = [AudioChannelLayoutTag](repeating: 0, count: count)
        let getStatus = AudioFormatGetProperty(
            kAudioFormatProperty_AvailableEncodeChannelLayoutTags,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &asbd,
            &propertySize,
            &tags
        )
        guard getStatus == noErr else { return [] }
        return Set(tags.filter { Int($0 & 0xFFFF) == channelCount })
    }

    nonisolated private static func makeAudioChannelLayoutData(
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

private final class IOSAVTranscodeSessionBox: @unchecked Sendable {
    nonisolated private struct State: Sendable {
        var isCancelled = false
        var didFail = false
        var didStartPumping = false
        var videoFinished = false
        var finishedAudioIndices: Set<Int> = []
        var lastReportedProgress = 0.0
        var lastReportTime: ContinuousClock.Instant = .now
    }

    nonisolated(unsafe) private let reader: AVAssetReader
    nonisolated(unsafe) private let writer: AVAssetWriter
    nonisolated(unsafe) private let videoOutput: AVAssetReaderOutput
    nonisolated(unsafe) private let videoInput: AVAssetWriterInput
    nonisolated(unsafe) private let audioTracks: [(output: AVAssetReaderTrackOutput, input: AVAssetWriterInput)]
    nonisolated private let sessionStartTime: CMTime
    nonisolated private let sessionStartSeconds: Double
    nonisolated private let durationSeconds: Double?
    nonisolated private let progressContinuation: AsyncStream<Double>.Continuation
    nonisolated private let state = Mutex(State())
    nonisolated private let videoQueue = DispatchQueue(label: "myconverter.ios.avtranscode.video")
    nonisolated private let audioQueue = DispatchQueue(label: "myconverter.ios.avtranscode.audio")
    nonisolated private let pumpGroup = DispatchGroup()

    nonisolated init(
        reader: AVAssetReader,
        writer: AVAssetWriter,
        videoOutput: AVAssetReaderOutput,
        videoInput: AVAssetWriterInput,
        audioTracks: [(output: AVAssetReaderTrackOutput, input: AVAssetWriterInput)],
        sessionStartTime: CMTime,
        durationSeconds: Double?,
        progressContinuation: AsyncStream<Double>.Continuation
    ) {
        self.reader = reader
        self.writer = writer
        self.videoOutput = videoOutput
        self.videoInput = videoInput
        self.audioTracks = audioTracks
        self.sessionStartTime = sessionStartTime
        let rawStartSeconds = CMTimeGetSeconds(sessionStartTime)
        self.sessionStartSeconds = (rawStartSeconds.isFinite && rawStartSeconds > 0) ? rawStartSeconds : 0
        self.durationSeconds = durationSeconds
        self.progressContinuation = progressContinuation
    }

    nonisolated func cancel() {
        let shouldWakePumps = state.withLock { current -> Bool in
            guard !current.isCancelled else { return false }
            current.isCancelled = true
            return current.didStartPumping
        }
        guard shouldWakePumps else { return }
        abortActivePumps()
    }

    nonisolated private func abortDueToFailure() {
        let shouldWakePumps = state.withLock { current -> Bool in
            guard !current.didFail && !current.isCancelled else { return false }
            current.didFail = true
            return current.didStartPumping
        }
        guard shouldWakePumps else { return }
        abortActivePumps()
    }

    nonisolated private func abortActivePumps() {
        videoQueue.async { [self] in
            finishVideoTrack(markInputFinished: false)
        }
        if !audioTracks.isEmpty {
            audioQueue.async { [self] in
                for index in audioTracks.indices {
                    finishAudioTrack(at: index, markInputFinished: false)
                }
            }
        }
    }

    nonisolated private func drainPumpQueues() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            videoQueue.async {
                continuation.resume()
            }
        }
        if !audioTracks.isEmpty {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                audioQueue.async {
                    continuation.resume()
                }
            }
        }
    }

    nonisolated func run() async throws {
        guard !state.withLock({ $0.isCancelled }) else {
            throw CancellationError()
        }

        guard writer.startWriting() else {
            throw writer.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetWriter")
        }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw reader.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetReader")
        }
        writer.startSession(atSourceTime: sessionStartTime)

        pumpGroup.enter()
        for _ in audioTracks.indices {
            pumpGroup.enter()
        }

        let alreadyCancelled = state.withLock { current -> Bool in
            current.didStartPumping = true
            return current.isCancelled
        }

        videoInput.requestMediaDataWhenReady(on: videoQueue) { [weak self] in
            guard let self else { return }
            self.pumpVideoSamples()
        }

        for (index, pair) in audioTracks.enumerated() {
            pair.input.requestMediaDataWhenReady(on: audioQueue) { [weak self] in
                guard let self else { return }
                self.pumpAudioSamples(at: index)
            }
        }

        if alreadyCancelled {
            abortActivePumps()
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            pumpGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                continuation.resume()
            }
        }

        // Ensure all in-flight pump callbacks on both serial queues have returned
        // before cancelling or finishing AVAssetReader / AVAssetWriter.
        await drainPumpQueues()

        if state.withLock({ $0.isCancelled }) || Task.isCancelled {
            if reader.status == .reading {
                reader.cancelReading()
            }
            if writer.status == .writing {
                writer.cancelWriting()
            }
            throw CancellationError()
        }

        if reader.status == .failed {
            if writer.status == .writing {
                writer.cancelWriting()
            }
            throw reader.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetReader")
        }

        if writer.status != .writing {
            if reader.status == .reading {
                reader.cancelReading()
            }
            throw writer.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetWriter")
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting {
                continuation.resume()
            }
        }

        if state.withLock({ $0.isCancelled }) || Task.isCancelled {
            throw CancellationError()
        }

        guard writer.status == .completed else {
            throw writer.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetWriter")
        }
    }

    nonisolated private func pumpVideoSamples() {
        if state.withLock({ $0.isCancelled || $0.didFail || $0.videoFinished }) {
            finishVideoTrack(markInputFinished: false)
            return
        }

        var shouldContinue = true
        while shouldContinue && videoInput.isReadyForMoreMediaData {
            autoreleasepool {
                if state.withLock({ $0.isCancelled || $0.didFail || $0.videoFinished }) {
                    finishVideoTrack(markInputFinished: false)
                    shouldContinue = false
                    return
                }
                if writer.status != .writing {
                    abortDueToFailure()
                    finishVideoTrack(markInputFinished: false)
                    shouldContinue = false
                    return
                }

                guard let sampleBuffer = videoOutput.copyNextSampleBuffer() else {
                    if reader.status == .failed {
                        abortDueToFailure()
                        finishVideoTrack(markInputFinished: false)
                    } else {
                        finishVideoTrack(markInputFinished: true)
                    }
                    shouldContinue = false
                    return
                }

                if !videoInput.append(sampleBuffer) {
                    abortDueToFailure()
                    finishVideoTrack(markInputFinished: false)
                    shouldContinue = false
                    return
                }

                let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
                reportVideoProgressIfNeeded(ptsSeconds: pts)
            }
        }
    }

    nonisolated private func pumpAudioSamples(at index: Int) {
        if state.withLock({ $0.isCancelled || $0.didFail || $0.finishedAudioIndices.contains(index) }) {
            finishAudioTrack(at: index, markInputFinished: false)
            return
        }

        let pair = audioTracks[index]
        var shouldContinue = true
        while shouldContinue && pair.input.isReadyForMoreMediaData {
            autoreleasepool {
                if state.withLock({ $0.isCancelled || $0.didFail || $0.finishedAudioIndices.contains(index) }) {
                    finishAudioTrack(at: index, markInputFinished: false)
                    shouldContinue = false
                    return
                }
                if writer.status != .writing {
                    abortDueToFailure()
                    finishAudioTrack(at: index, markInputFinished: false)
                    shouldContinue = false
                    return
                }

                guard let sampleBuffer = pair.output.copyNextSampleBuffer() else {
                    if reader.status == .failed {
                        abortDueToFailure()
                        finishAudioTrack(at: index, markInputFinished: false)
                    } else {
                        finishAudioTrack(at: index, markInputFinished: true)
                    }
                    shouldContinue = false
                    return
                }

                if !pair.input.append(sampleBuffer) {
                    abortDueToFailure()
                    finishAudioTrack(at: index, markInputFinished: false)
                    shouldContinue = false
                    return
                }
            }
        }
    }

    nonisolated private func finishVideoTrack(markInputFinished: Bool) {
        let shouldFinish = state.withLock { current -> Bool in
            guard !current.videoFinished else { return false }
            current.videoFinished = true
            return true
        }
        guard shouldFinish else { return }
        if markInputFinished && !state.withLock({ $0.isCancelled || $0.didFail }) && writer.status == .writing {
            videoInput.markAsFinished()
        }
        pumpGroup.leave()
    }

    nonisolated private func finishAudioTrack(at index: Int, markInputFinished: Bool) {
        let shouldFinish = state.withLock { current -> Bool in
            current.finishedAudioIndices.insert(index).inserted
        }
        guard shouldFinish else { return }
        if markInputFinished && !state.withLock({ $0.isCancelled || $0.didFail }) && writer.status == .writing {
            audioTracks[index].input.markAsFinished()
        }
        pumpGroup.leave()
    }

    nonisolated private func reportVideoProgressIfNeeded(ptsSeconds: Double) {
        guard ptsSeconds.isFinite,
              let duration = durationSeconds,
              duration.isFinite,
              duration > 0 else {
            return
        }

        let elapsedSeconds = max(0, ptsSeconds - sessionStartSeconds)
        let candidate = min(max(elapsedSeconds / duration, 0), 0.99)
        let emitted: Double? = state.withLock { current in
            guard !current.isCancelled else { return nil }
            guard candidate > current.lastReportedProgress else { return nil }
            let now = ContinuousClock.now
            let intervalElapsed = current.lastReportTime.duration(to: now) >= .milliseconds(33)
            let stepAdvanced = candidate - current.lastReportedProgress >= 0.002
            guard stepAdvanced || intervalElapsed else { return nil }
            current.lastReportedProgress = candidate
            current.lastReportTime = now
            return candidate
        }

        if let emitted {
            progressContinuation.yield(emitted)
        }
    }
}
#endif
