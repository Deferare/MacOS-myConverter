import Foundation

enum FFmpegVideoEncodingSupport {
    nonisolated static let hdrCapableEncoders: Set<String> = [
        "hevc_videotoolbox",
        "libx265",
        "libsvtav1",
        "libaom-av1",
        "librav1e",
        "libvpx-vp9",
        "vp9",
        "prores",
        "prores_aw",
        "prores_ks",
        "prores_videotoolbox"
    ]

    nonisolated static func canStreamCopyVideo(
        sourceCodec: String?,
        toMuxer resolvedMuxer: String?
    ) -> Bool {
        guard let codec = sourceCodec?.lowercased(), !codec.isEmpty,
              let muxer = resolvedMuxer?.lowercased(), !muxer.isEmpty else {
            return false
        }

        switch muxer {
        case "mp4":
            // Exclude VP9 from MP4 stream copy so WebM->MP4 transcodes to Apple-playable H.264/HEVC.
            return ["h264", "hevc", "av1", "mpeg4", "mpeg2video"].contains(codec)
        case "mov":
            return ["h264", "hevc", "prores", "mpeg4", "mjpeg", "mpeg2video"].contains(codec)
        case "ipod":
            return ["h264", "mpeg4"].contains(codec)
        case "matroska":
            return true
        case "webm":
            return ["vp8", "vp9", "av1"].contains(codec)
        case "mpegts":
            return ["h264", "hevc", "mpeg2video"].contains(codec)
        case "flv":
            return codec == "h264"
        case "avi":
            return ["h264", "mpeg4", "mjpeg", "mpeg2video"].contains(codec)
        case "3gp":
            return ["h264", "mpeg4", "h263"].contains(codec)
        case "ogg":
            return ["vp8", "theora"].contains(codec)
        default:
            return false
        }
    }

    nonisolated static func canStreamCopyAudio(
        sourceCodec: String?,
        toMuxer resolvedMuxer: String?
    ) -> Bool {
        guard let codec = sourceCodec?.lowercased(), !codec.isEmpty,
              let muxer = resolvedMuxer?.lowercased(), !muxer.isEmpty else {
            return false
        }

        switch muxer {
        case "mp4":
            // Keep MP4 stream copy restricted to Apple QuickTime/iOS-compatible audio codecs.
            return ["aac", "alac", "mp3", "ac3", "eac3"].contains(codec)
        case "mov":
            return FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: codec, toMuxer: "mov")
        case "ipod":
            return ["aac", "alac"].contains(codec)
        case "matroska":
            return true
        case "webm":
            return ["opus", "vorbis"].contains(codec)
        case "mpegts":
            return ["aac", "mp3", "ac3", "eac3"].contains(codec)
        case "flv":
            return ["aac", "mp3"].contains(codec)
        case "avi":
            return ["mp3", "ac3"].contains(codec)
                || FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: codec, toMuxer: "wav")
        case "3gp":
            return ["aac", "amr_nb", "amr_wb"].contains(codec)
        case "ogg":
            return ["opus", "vorbis", "flac"].contains(codec)
        default:
            return false
        }
    }

    nonisolated static func canStreamCopyAllAudio(
        sourceCodecs: [String],
        toMuxer resolvedMuxer: String?
    ) -> Bool {
        guard !sourceCodecs.isEmpty else { return false }
        return sourceCodecs.allSatisfy { canStreamCopyAudio(sourceCodec: $0, toMuxer: resolvedMuxer) }
    }

    nonisolated static func shouldApplyHEVCTagForStreamCopy(
        sourceVideoCodec: String?,
        resolvedMuxer: String?
    ) -> Bool {
        guard sourceVideoCodec?.lowercased() == "hevc",
              let muxer = resolvedMuxer?.lowercased() else {
            return false
        }
        return muxer == "mp4" || muxer == "mov"
    }

    nonisolated enum SourceVideoCodecTier: Sendable {
        case h264OrLegacy
        case hevcOrVP9
        case av1

        nonisolated static func fromFFmpegCodecName(_ name: String?) -> SourceVideoCodecTier? {
            guard let codec = name?.lowercased(), !codec.isEmpty else { return nil }
            switch codec {
            case "av1":
                return .av1
            case "hevc", "h265", "vp9":
                return .hevcOrVP9
            default:
                return .h264OrLegacy
            }
        }
    }

    nonisolated private static func baselineHardwareBitRateKbps(
        isHEVC: Bool,
        outputWidth: Int,
        outputHeight: Int,
        outputFPS: Double,
        quality: VideoQualityPreset,
        preservesHDR: Bool = false
    ) -> Double {
        let base1080p30Kbps: Double
        if isHEVC {
            switch quality {
            case .best: base1080p30Kbps = 14_000
            case .high: base1080p30Kbps = 9_000
            case .balanced: base1080p30Kbps = 5_500
            case .compact: base1080p30Kbps = 3_000
            }
        } else {
            switch quality {
            case .best: base1080p30Kbps = 20_000
            case .high: base1080p30Kbps = 13_000
            case .balanced: base1080p30Kbps = 7_500
            case .compact: base1080p30Kbps = 4_000
            }
        }

        let outPixels = max(1.0, Double(max(1, outputWidth)) * Double(max(1, outputHeight)))
        let pixelRatio = outPixels / Double(1920 * 1080)
        let resolutionFactor = min(max(pixelRatio, 0.30), 10.0)
        let normalizedOutFPS = (outputFPS.isFinite && outputFPS > 0) ? outputFPS : 30.0
        let fpsFactor = min(max(pow(normalizedOutFPS / 30.0, 0.75), 0.75), 2.8)
        let hdrFactor = preservesHDR ? 1.20 : 1.0

        return base1080p30Kbps * resolutionFactor * fpsFactor * hdrFactor
    }

    nonisolated static func recommendedIOSHardwareBitRateKbps(
        isHEVC: Bool,
        outputWidth: Int,
        outputHeight: Int,
        outputFPS: Double,
        quality: VideoQualityPreset,
        preservesHDR: Bool = false,
        sourceWidth: Int? = nil,
        sourceHeight: Int? = nil,
        sourceFPS: Double? = nil,
        sourceBitRateBps: Double? = nil,
        sourceCodecTier: SourceVideoCodecTier? = nil
    ) -> Int {
        let outPixels = max(1.0, Double(max(1, outputWidth)) * Double(max(1, outputHeight)))
        let normalizedOutFPS = (outputFPS.isFinite && outputFPS > 0) ? outputFPS : 30.0
        var targetKbps = baselineHardwareBitRateKbps(
            isHEVC: isHEVC,
            outputWidth: outputWidth,
            outputHeight: outputHeight,
            outputFPS: normalizedOutFPS,
            quality: quality,
            preservesHDR: preservesHDR
        )

        // Adapt to source bitrate when available so 4K->2K downscales fit 2K cleanly,
        // high-bitrate masters retain headroom, and already-compressed sources never bloat.
        if let sourceBitRateBps, sourceBitRateBps.isFinite, sourceBitRateBps > 0 {
            let sourceKbps = sourceBitRateBps / 1000.0
            let srcPixels: Double
            if let sourceWidth, let sourceHeight, sourceWidth > 0, sourceHeight > 0 {
                srcPixels = Double(sourceWidth) * Double(sourceHeight)
            } else {
                srcPixels = outPixels
            }
            let pixelScale = min(1.0, outPixels / max(1.0, srcPixels))
            let normalizedSrcFPS = (sourceFPS.flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }) ?? normalizedOutFPS
            let fpsScale = min(1.0, normalizedOutFPS / max(1.0, normalizedSrcFPS))

            let codecScale: Double
            switch sourceCodecTier {
            case .av1:
                codecScale = isHEVC ? 1.30 : 1.75
            case .hevcOrVP9:
                codecScale = isHEVC ? 1.0 : 1.35
            case .h264OrLegacy:
                codecScale = isHEVC ? 0.80 : 1.0
            case nil:
                codecScale = 1.0
            }

            let scaledSourceKbps = sourceKbps * pow(pixelScale, 0.85) * pow(fpsScale, 0.75) * codecScale
            let hdrSourceHeadroom = preservesHDR ? 1.10 : 1.0
            switch quality {
            case .best:
                let sourceCeiling = scaledSourceKbps * 1.15 * hdrSourceHeadroom
                targetKbps = min(sourceCeiling, targetKbps * 1.50)
            case .high:
                let sourceCeiling = scaledSourceKbps * 0.95 * hdrSourceHeadroom
                targetKbps = min(sourceCeiling, targetKbps * 1.25)
            case .balanced:
                let sourceCeiling = scaledSourceKbps * 0.75 * hdrSourceHeadroom
                targetKbps = min(sourceCeiling, targetKbps)
            case .compact:
                let sourceCeiling = scaledSourceKbps * 0.50 * hdrSourceHeadroom
                targetKbps = min(sourceCeiling, targetKbps)
            }
        }

        let maxKbps: Double = isHEVC ? 180_000 : 240_000
        let safeTargetKbps = targetKbps.isFinite ? targetKbps : 8_000
        return Int(min(max(safeTargetKbps, 800), maxKbps).rounded())
    }

    nonisolated static func qualityArguments(
        forVideoCodec videoCodec: String?,
        preset: VideoQualityPreset,
        preserveTenBitHDR: Bool = false,
        targetResolution: (width: Int, height: Int)? = nil,
        targetFrameRate: Int? = nil,
        sourceMetadata: FFmpegSourceStreamMetadata? = nil
    ) -> [String] {
        guard let codec = videoCodec?.lowercased(), codec != "copy" else {
            return []
        }

        if codec == "prores_videotoolbox" {
            let profile: String
            if sourceMetadata?.hasAlpha == true {
                profile = "4444"
            } else {
                switch preset {
                case .best: profile = "hq"
                case .high, .balanced: profile = "standard"
                case .compact: profile = "lt"
                }
            }
            #if os(iOS)
            return ["-profile:v", profile]
            #else
            return ["-allow_sw", "1", "-power_efficient", "0", "-profile:v", profile]
            #endif
        }

        if codec == "prores_ks" || codec == "prores_aw" || codec == "prores" {
            let profileIndex: String
            if sourceMetadata?.hasAlpha == true {
                profileIndex = "4"
            } else {
                switch preset {
                case .best: profileIndex = "3"
                case .high, .balanced: profileIndex = "2"
                case .compact: profileIndex = "1"
                }
            }
            return ["-profile:v", profileIndex]
        }

        if codec.hasSuffix("_videotoolbox") {
            let isHEVC = codec == "hevc_videotoolbox"
            let outDims: (width: Int, height: Int)
            if let oriented = sourceMetadata?.orientedDimensions {
                if let targetResolution, targetResolution.width > 0, targetResolution.height > 0 {
                    outDims = computeEvenPortraitAwareDimensions(
                        sourceWidth: oriented.width,
                        sourceHeight: oriented.height,
                        maxDimensions: targetResolution
                    )
                } else {
                    outDims = oriented
                }
            } else if let targetResolution, targetResolution.width > 0, targetResolution.height > 0 {
                outDims = targetResolution
            } else {
                outDims = (1920, 1080)
            }
            let effectiveFPS = targetFrameRate.flatMap { $0 > 0 ? Double($0) : nil }
                ?? sourceMetadata?.frameRate
                ?? 30.0

            #if os(iOS)
            // iOS/iPadOS VideoToolbox does not support macOS-only `-allow_sw` or `-q:v` constant quality mode;
            // compute hardware-supported average bitrate (`-b:v`) scaled to output resolution, FPS, and HDR.
            let kbps = recommendedIOSHardwareBitRateKbps(
                isHEVC: isHEVC,
                outputWidth: outDims.width,
                outputHeight: outDims.height,
                outputFPS: effectiveFPS,
                quality: preset,
                preservesHDR: preserveTenBitHDR,
                sourceWidth: sourceMetadata?.width,
                sourceHeight: sourceMetadata?.height,
                sourceFPS: sourceMetadata?.frameRate,
                sourceBitRateBps: sourceMetadata?.videoBitRateKbps.map { $0 * 1000.0 },
                sourceCodecTier: SourceVideoCodecTier.fromFFmpegCodecName(sourceMetadata?.videoCodec)
            )
            var flags = ["-b:v", "\(kbps)k"]
            #else
            var flags: [String]
            if let sourceBitRateKbps = sourceMetadata?.videoBitRateKbps,
               sourceBitRateKbps.isFinite,
               sourceBitRateKbps > 0 {
                let baselineKbps = baselineHardwareBitRateKbps(
                    isHEVC: isHEVC,
                    outputWidth: outDims.width,
                    outputHeight: outDims.height,
                    outputFPS: effectiveFPS,
                    quality: preset,
                    preservesHDR: preserveTenBitHDR
                )
                let cappedKbps = recommendedIOSHardwareBitRateKbps(
                    isHEVC: isHEVC,
                    outputWidth: outDims.width,
                    outputHeight: outDims.height,
                    outputFPS: effectiveFPS,
                    quality: preset,
                    preservesHDR: preserveTenBitHDR,
                    sourceWidth: sourceMetadata?.width,
                    sourceHeight: sourceMetadata?.height,
                    sourceFPS: sourceMetadata?.frameRate,
                    sourceBitRateBps: sourceBitRateKbps * 1000.0,
                    sourceCodecTier: SourceVideoCodecTier.fromFFmpegCodecName(sourceMetadata?.videoCodec)
                )
                if Double(cappedKbps) < baselineKbps * 0.50 {
                    flags = ["-allow_sw", "1", "-power_efficient", "0", "-b:v", "\(cappedKbps)k"]
                } else {
                    let qValue: Int
                    switch preset {
                    case .best: qValue = 70
                    case .high: qValue = 62
                    case .balanced: qValue = 54
                    case .compact: qValue = 44
                    }
                    flags = ["-allow_sw", "1", "-power_efficient", "0", "-q:v", "\(qValue)"]
                }
            } else {
                let qValue: Int
                switch preset {
                case .best: qValue = 70
                case .high: qValue = 62
                case .balanced: qValue = 54
                case .compact: qValue = 44
                }
                flags = ["-allow_sw", "1", "-power_efficient", "0", "-q:v", "\(qValue)"]
            }
            #endif
            if codec == "h264_videotoolbox" {
                flags.append(contentsOf: ["-profile:v", "high"])
            } else if codec == "hevc_videotoolbox" {
                flags.append(contentsOf: ["-profile:v", preserveTenBitHDR ? "main10" : "main"])
            }
            return flags
        }

        switch codec {
        case "libsvtav1":
            let params = FFmpegExecutionBudget.svtAV1Params()
            switch preset {
            case .best: return ["-crf", "18", "-preset", "5", "-svtav1-params", params]
            case .high: return ["-crf", "22", "-preset", "6", "-svtav1-params", params]
            case .balanced: return ["-crf", "28", "-preset", "6", "-svtav1-params", params]
            case .compact: return ["-crf", "35", "-preset", "7", "-svtav1-params", params]
            }
        case "libaom-av1":
            let outDims = resolvedOutputDimensions(targetResolution: targetResolution, sourceMetadata: sourceMetadata)
            let tileArgs = aomAV1TileArguments(width: outDims.width, height: outDims.height)
            switch preset {
            case .best: return ["-b:v", "0", "-crf", "18", "-cpu-used", "4", "-row-mt", "1"] + tileArgs
            case .high: return ["-b:v", "0", "-crf", "22", "-cpu-used", "5", "-row-mt", "1"] + tileArgs
            case .balanced: return ["-b:v", "0", "-crf", "28", "-cpu-used", "6", "-row-mt", "1"] + tileArgs
            case .compact: return ["-b:v", "0", "-crf", "35", "-cpu-used", "6", "-row-mt", "1"] + tileArgs
            }
        case "librav1e":
            switch preset {
            case .best: return ["-qp", "50", "-speed", "5"]
            case .high: return ["-qp", "72", "-speed", "6"]
            case .balanced: return ["-qp", "100", "-speed", "6"]
            case .compact: return ["-qp", "135", "-speed", "7"]
            }
        case "libvpx-vp9", "vp9":
            let outDims = resolvedOutputDimensions(targetResolution: targetResolution, sourceMetadata: sourceMetadata)
            let tileArgs = vp9TileArguments(width: outDims.width, height: outDims.height)
            switch preset {
            case .best: return ["-b:v", "0", "-crf", "18", "-row-mt", "1"] + tileArgs + ["-cpu-used", "1"]
            case .high: return ["-b:v", "0", "-crf", "22", "-row-mt", "1"] + tileArgs + ["-cpu-used", "2"]
            case .balanced: return ["-b:v", "0", "-crf", "28", "-row-mt", "1"] + tileArgs + ["-cpu-used", "3"]
            case .compact: return ["-b:v", "0", "-crf", "35", "-row-mt", "1"] + tileArgs + ["-cpu-used", "4"]
            }
        case "libvpx", "vp8":
            switch preset {
            case .best: return ["-crf", "4", "-b:v", "12M", "-slices", "4"]
            case .high: return ["-crf", "8", "-b:v", "8M", "-slices", "4"]
            case .balanced: return ["-crf", "14", "-b:v", "4M", "-slices", "4"]
            case .compact: return ["-crf", "22", "-b:v", "2M", "-slices", "4"]
            }
        case "libx264":
            switch preset {
            case .best: return ["-crf", "18"]
            case .high: return ["-crf", "20"]
            case .balanced: return ["-crf", "23"]
            case .compact: return ["-crf", "28"]
            }
        case "libx265":
            var args: [String]
            switch preset {
            case .best: args = ["-crf", "19"]
            case .high: args = ["-crf", "22"]
            case .balanced: args = ["-crf", "25"]
            case .compact: args = ["-crf", "30"]
            }
            if let x265Params = FFmpegExecutionBudget.x265Params() {
                args.append(contentsOf: ["-x265-params", x265Params])
            }
            return args
        case "mpeg4", "mpeg2video":
            switch preset {
            case .best: return ["-q:v", "2"]
            case .high: return ["-q:v", "3"]
            case .balanced: return ["-q:v", "5"]
            case .compact: return ["-q:v", "8"]
            }
        default:
            return []
        }
    }

    nonisolated private static func resolvedOutputDimensions(
        targetResolution: (width: Int, height: Int)?,
        sourceMetadata: FFmpegSourceStreamMetadata?
    ) -> (width: Int, height: Int) {
        if let oriented = sourceMetadata?.orientedDimensions {
            if let targetResolution, targetResolution.width > 0, targetResolution.height > 0 {
                return computeEvenPortraitAwareDimensions(
                    sourceWidth: oriented.width,
                    sourceHeight: oriented.height,
                    maxDimensions: targetResolution
                )
            }
            return oriented
        }
        if let targetResolution, targetResolution.width > 0, targetResolution.height > 0 {
            return targetResolution
        }
        return (1920, 1080)
    }

    nonisolated static func vp9TileArguments(width: Int, height: Int) -> [String] {
        let longEdge = max(width, height)
        if longEdge >= 2560 {
            return ["-tile-columns", "3", "-tile-rows", "1"]
        }
        if longEdge >= 1024 {
            return ["-tile-columns", "2"]
        }
        return ["-tile-columns", "1"]
    }

    nonisolated static func aomAV1TileArguments(width: Int, height: Int) -> [String] {
        let longEdge = max(width, height)
        if longEdge >= 2560 {
            return ["-tiles", "4x2"]
        }
        if longEdge >= 1024 {
            return ["-tiles", "2x2"]
        }
        return ["-tiles", "2x1"]
    }

    nonisolated static func explicitBitRateEncoderFlags(
        forVideoCodec videoCodec: String?,
        preserveTenBitHDR: Bool,
        targetResolution: (width: Int, height: Int)? = nil,
        sourceMetadata: FFmpegSourceStreamMetadata? = nil
    ) -> [String] {
        guard let codec = videoCodec?.lowercased() else { return [] }
        if codec == "libvpx-vp9" || codec == "vp9" {
            let outDims = resolvedOutputDimensions(targetResolution: targetResolution, sourceMetadata: sourceMetadata)
            return ["-row-mt", "1"] + vp9TileArguments(width: outDims.width, height: outDims.height) + ["-cpu-used", "2"]
        }
        if codec == "libvpx" || codec == "vp8" {
            return ["-slices", "4"]
        }
        if codec == "libsvtav1" {
            return ["-preset", "6", "-svtav1-params", FFmpegExecutionBudget.svtAV1Params()]
        }
        if codec == "libaom-av1" {
            let outDims = resolvedOutputDimensions(targetResolution: targetResolution, sourceMetadata: sourceMetadata)
            return ["-cpu-used", "4", "-row-mt", "1"] + aomAV1TileArguments(width: outDims.width, height: outDims.height)
        }
        if codec == "libx265", let x265Params = FFmpegExecutionBudget.x265Params() {
            return ["-x265-params", x265Params]
        }
        if codec == "prores_ks" || codec == "prores_aw" || codec == "prores" {
            return sourceMetadata?.hasAlpha == true ? ["-profile:v", "4"] : []
        }
        guard codec.hasSuffix("_videotoolbox") else { return [] }
        #if os(iOS)
        var flags: [String] = []
        #else
        var flags = ["-allow_sw", "1", "-power_efficient", "0"]
        #endif
        if codec == "h264_videotoolbox" {
            flags.append(contentsOf: ["-profile:v", "high"])
        } else if codec == "hevc_videotoolbox" {
            flags.append(contentsOf: ["-profile:v", preserveTenBitHDR ? "main10" : "main"])
        } else if codec == "prores_videotoolbox", sourceMetadata?.hasAlpha == true {
            flags.append(contentsOf: ["-profile:v", "4444"])
        }
        return flags
    }

    nonisolated enum VideoToolboxHardwareDecodeMode: Equatable, Sendable {
        case disabled
        case hardwareToSystemMemory
        case zeroCopy
    }

    nonisolated private static let sharedVideoToolboxDecodeCodecs: Set<String> = [
        "h264",
        "hevc",
        "h265",
        "prores",
        "vp9",
        "mpeg4",
        "mpeg2video",
        "mpeg1video",
        "h263"
    ]

    nonisolated static func supportsVideoToolboxHardwareDecode(
        sourceVideoCodec: String?,
        isMacOS: Bool = {
            #if os(macOS)
            true
            #else
            false
            #endif
        }()
    ) -> Bool {
        guard let codec = sourceVideoCodec?.lowercased(), !codec.isEmpty else {
            return false
        }
        if sharedVideoToolboxDecodeCodecs.contains(codec) {
            return true
        }
        return isMacOS && codec == "av1"
    }

    nonisolated private static let displayMatrixCapableMuxers: Set<String> = [
        "mp4",
        "mov",
        "ipod",
        "matroska"
    ]

    nonisolated static func recommendedVideoToolboxHardwareDecodeMode(
        sourceMetadata: FFmpegSourceStreamMetadata?,
        videoCodec: String?,
        usesCPUScaleFilter: Bool,
        usesVideoToolboxToneMap: Bool,
        usesSoftwareToneMap: Bool,
        preservesTenBit: Bool,
        resolvedMuxer: String? = nil,
        isMacOS: Bool = {
            #if os(macOS)
            true
            #else
            false
            #endif
        }()
    ) -> VideoToolboxHardwareDecodeMode {
        guard let targetCodec = videoCodec?.lowercased(), targetCodec != "copy" else {
            return .disabled
        }
        guard sourceMetadata?.hasAlpha != true else {
            return .disabled
        }
        guard supportsVideoToolboxHardwareDecode(
            sourceVideoCodec: sourceMetadata?.videoCodec,
            isMacOS: isMacOS
        ) else {
            return .disabled
        }

        let targetIsVideoToolbox = targetCodec.hasSuffix("_videotoolbox")
        let hasNonZeroRotation = sourceMetadata?.hasNonZeroRotation == true
        let sourceIsChroma420 = sourceMetadata?.isChroma420 ?? true
        if usesVideoToolboxToneMap {
            // Zero-copy videotoolbox_vld bypasses FFmpeg autorotate, and `hwdownload,format=p010le`
            // requires 10-bit 4:2:0 hardware frames. Rotated, non-4:2:0 (e.g. ProRes 422 HQ HDR),
            // or 8-bit HDR-tagged sources decode to system memory so autorotate + `format=p010le,hwupload` succeed first try.
            let canZeroCopyToneMap = !hasNonZeroRotation
                && sourceMetadata?.isTenBit == true
                && sourceIsChroma420
            return canZeroCopyToneMap ? .zeroCopy : .hardwareToSystemMemory
        }
        if usesSoftwareToneMap {
            return .hardwareToSystemMemory
        }

        if usesCPUScaleFilter {
            // On macOS, CPU decode + CPU Lanczos scale runs concurrently with the Media Engine encoder
            // without contending for the shared VideoToolbox silicon (~2x faster on 4K->1080p downscales).
            if isMacOS && targetIsVideoToolbox {
                return .disabled
            }
            return .hardwareToSystemMemory
        }

        if targetIsVideoToolbox {
            if !isMacOS {
                // On iOS/iPadOS, in-process FFmpeg-iOS can deadlock at 0% on zero-copy
                // `videotoolbox_vld` -> `*_videotoolbox` pipelines (notably MKV -> MP4 HEVC).
                // Keep hardware VideoToolbox decoding via system memory for reliable throughput.
                return .hardwareToSystemMemory
            }
            if hasNonZeroRotation,
               let muxer = resolvedMuxer?.lowercased(),
               !displayMatrixCapableMuxers.contains(muxer) {
                // Containers like AVI/FLV/MPEG-TS/3GP drop display-matrix rotation tags; decode
                // to system memory so FFmpeg autorotates frames upright before HW encoding.
                return .hardwareToSystemMemory
            }
            if !sourceIsChroma420,
               (targetCodec == "h264_videotoolbox" || targetCodec == "hevc_videotoolbox") {
                // H.264/HEVC VideoToolbox encoders only accept 4:2:0 surfaces; decode 4:2:2/4:4:4
                // sources (e.g. ProRes 422 / XAVC 4:2:2) to system memory for clean 4:2:0 conversion.
                return .hardwareToSystemMemory
            }
            if sourceMetadata?.isTenBit == true {
                let targetSupportsTenBitZeroCopy =
                    (targetCodec == "hevc_videotoolbox" && preservesTenBit)
                    || targetCodec == "prores_videotoolbox"
                return targetSupportsTenBitZeroCopy ? .zeroCopy : .hardwareToSystemMemory
            }
            return .zeroCopy
        }

        // For CPU video encoders (AV1/VP9/ProRes CPU/MPEG-4/etc.), offload decode to Media Engine.
        return .hardwareToSystemMemory
    }

    nonisolated static func encoderSupportsHDRPreservation(_ videoCodec: String?) -> Bool {
        guard let codec = videoCodec?.lowercased() else { return false }
        return hdrCapableEncoders.contains(codec)
    }

    nonisolated static func tenBitHDRPixelFormat(forVideoCodec videoCodec: String?) -> String? {
        guard let codec = videoCodec?.lowercased() else { return nil }
        switch codec {
        case "hevc_videotoolbox":
            return "p010le"
        case "libx265", "libsvtav1", "libaom-av1", "librav1e", "libvpx-vp9", "vp9":
            return "yuv420p10le"
        default:
            // ProRes encoders negotiate 10-bit 4:2:2 / 4:4:4 natively.
            return nil
        }
    }

    nonisolated static func makeVideoToolboxToneMapFilter(
        sourceMetadata: FFmpegSourceStreamMetadata?,
        targetResolution: (width: Int, height: Int)?,
        expectsHardwareFrames: Bool = false,
        outputPixelFormat: String = "yuv420p"
    ) -> String {
        var scaleOptions: [String] = []
        if let targetResolution, targetResolution.width > 0, targetResolution.height > 0 {
            if let oriented = sourceMetadata?.orientedDimensions {
                let evenTarget = computeEvenPortraitAwareDimensions(
                    sourceWidth: oriented.width,
                    sourceHeight: oriented.height,
                    maxDimensions: targetResolution
                )
                if evenTarget.width != oriented.width || evenTarget.height != oriented.height {
                    scaleOptions.append("w=\(evenTarget.width)")
                    scaleOptions.append("h=\(evenTarget.height)")
                }
            } else {
                let evenW = max(2, (targetResolution.width / 2) * 2)
                let evenH = max(2, (targetResolution.height / 2) * 2)
                scaleOptions.append("w=\(evenW)")
                scaleOptions.append("h=\(evenH)")
            }
        } else if let oriented = sourceMetadata?.orientedDimensions,
                  !oriented.width.isMultiple(of: 2) || !oriented.height.isMultiple(of: 2) {
            scaleOptions.append("w=\(max(2, (oriented.width / 2) * 2))")
            scaleOptions.append("h=\(max(2, (oriented.height / 2) * 2))")
        }

        scaleOptions.append(contentsOf: [
            "color_matrix=bt709",
            "color_primaries=bt709",
            "color_transfer=bt709"
        ])
        let scalePart = "scale_vt=\(scaleOptions.joined(separator: ":"))"
        if expectsHardwareFrames {
            return "\(scalePart),hwdownload,format=p010le,format=\(outputPixelFormat)"
        }
        return "format=p010le,hwupload,\(scalePart),hwdownload,format=p010le,format=\(outputPixelFormat)"
    }

    nonisolated static func makeSoftwareToneMapFilter(
        sourceMetadata: FFmpegSourceStreamMetadata?,
        targetResolution: (width: Int, height: Int)?
    ) -> String {
        var parts: [String] = []
        if let targetResolution, targetResolution.width > 0, targetResolution.height > 0 {
            if let oriented = sourceMetadata?.orientedDimensions {
                let evenTarget = computeEvenPortraitAwareDimensions(
                    sourceWidth: oriented.width,
                    sourceHeight: oriented.height,
                    maxDimensions: targetResolution
                )
                if evenTarget.width != oriented.width || evenTarget.height != oriented.height {
                    parts.append("scale=w=\(evenTarget.width):h=\(evenTarget.height):flags=lanczos")
                }
            } else {
                let longEdge = max(targetResolution.width, targetResolution.height)
                let shortEdge = min(targetResolution.width, targetResolution.height)
                let widthExpr = "if(gte(iw,ih),min(iw,\(longEdge)),min(iw,\(shortEdge)))"
                let heightExpr = "if(gte(iw,ih),min(ih,\(shortEdge)),min(ih,\(longEdge)))"
                parts.append("scale=w='\(widthExpr)':h='\(heightExpr)':force_original_aspect_ratio=decrease:force_divisible_by=2:flags=lanczos")
            }
        } else if let oriented = sourceMetadata?.orientedDimensions,
                  !oriented.width.isMultiple(of: 2) || !oriented.height.isMultiple(of: 2) {
            parts.append("scale=w=\(max(2, (oriented.width / 2) * 2)):h=\(max(2, (oriented.height / 2) * 2)):flags=lanczos")
        }

        parts.append(makeSoftwareHDRToSDRToneMapChain(sourceMetadata: sourceMetadata))
        return parts.joined(separator: ",")
    }

    nonisolated static func makeSoftwareHDRToSDRToneMapChain(
        sourceMetadata: FFmpegSourceStreamMetadata?
    ) -> String {
        let inputTransfer = sourceMetadata?.colorTransfer?.lowercased() ?? "smpte2084"
        let inputPrimaries = sourceMetadata?.colorPrimaries?.lowercased() ?? "bt2020"
        let inputMatrix = sourceMetadata?.colorSpace?.lowercased() ?? "bt2020nc"
        return [
            "setparams=color_primaries=\(inputPrimaries):color_trc=\(inputTransfer):colorspace=\(inputMatrix)",
            "zscale=t=linear:npl=100",
            "format=gbrpf32le",
            "zscale=p=bt709",
            "tonemap=tonemap=hable:desat=0",
            "zscale=t=bt709:m=bt709:r=tv",
            "format=yuv420p"
        ].joined(separator: ",")
    }

    nonisolated static func computeEvenPortraitAwareDimensions(
        sourceWidth: Int,
        sourceHeight: Int,
        maxDimensions: (width: Int, height: Int)
    ) -> (width: Int, height: Int) {
        let longEdge = Double(max(maxDimensions.width, maxDimensions.height))
        let shortEdge = Double(min(maxDimensions.width, maxDimensions.height))
        let boundW = sourceWidth >= sourceHeight ? longEdge : shortEdge
        let boundH = sourceWidth >= sourceHeight ? shortEdge : longEdge
        let scale = min(1.0, min(boundW / Double(max(1, sourceWidth)), boundH / Double(max(1, sourceHeight))))
        let rawW = max(2, Int((Double(sourceWidth) * scale).rounded()))
        let rawH = max(2, Int((Double(sourceHeight) * scale).rounded()))
        let evenW = max(2, (rawW / 2) * 2)
        let evenH = max(2, (rawH / 2) * 2)
        return (evenW, evenH)
    }

    nonisolated static func needsDownscale(
        sourceMetadata: FFmpegSourceStreamMetadata?,
        targetResolution: (width: Int, height: Int)
    ) -> Bool {
        guard targetResolution.width > 0, targetResolution.height > 0 else {
            return false
        }
        guard let oriented = sourceMetadata?.orientedDimensions else {
            return true
        }
        let longEdge = max(targetResolution.width, targetResolution.height)
        let shortEdge = min(targetResolution.width, targetResolution.height)
        let boundW = oriented.width >= oriented.height ? longEdge : shortEdge
        let boundH = oriented.width >= oriented.height ? shortEdge : longEdge
        return oriented.width > boundW || oriented.height > boundH
    }

    nonisolated static func hevcAlphaQuality(for preset: VideoQualityPreset) -> Double {
        switch preset {
        case .best: return 0.90
        case .high: return 0.85
        case .balanced: return 0.75
        case .compact: return 0.65
        }
    }

    nonisolated static func canUseSinglePassGIFPalette(
        durationSeconds: Double?,
        playbackSpeed: Double?,
        targetFrameRate: Int?,
        targetResolution: (width: Int, height: Int)?,
        sourceMetadata: FFmpegSourceStreamMetadata?,
        physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory,
        activeWorkerCount: Int = FFmpegExecutionBudget.activeBatchWorkerCount,
        isMacOS: Bool = {
            #if os(macOS)
            true
            #else
            false
            #endif
        }()
    ) -> Bool {
        guard let durationSeconds, durationSeconds.isFinite, durationSeconds > 0 else {
            return false
        }
        let effectiveSpeed = (playbackSpeed.flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }) ?? 1.0
        let outputDuration = durationSeconds / effectiveSpeed
        guard outputDuration.isFinite, outputDuration > 0, outputDuration <= 60 else {
            return false
        }

        let effectiveFPS: Double
        if let targetFrameRate {
            effectiveFPS = Double(max(1, min(targetFrameRate, 50)))
        } else {
            let sourceFPS = sourceMetadata?.frameRate ?? 30.0
            effectiveFPS = sourceFPS > 20.0 ? 20.0 : max(1.0, sourceFPS)
        }

        let maxBounds = targetResolution ?? (width: 1920, height: 1920)
        guard maxBounds.width > 0, maxBounds.height > 0 else { return false }

        let outputDims: (width: Int, height: Int)
        if let oriented = sourceMetadata?.orientedDimensions {
            outputDims = computeEvenPortraitAwareDimensions(
                sourceWidth: oriented.width,
                sourceHeight: oriented.height,
                maxDimensions: maxBounds
            )
        } else if let targetResolution {
            outputDims = targetResolution
        } else {
            return false
        }

        let estimatedFrames = ceil(outputDuration * effectiveFPS) + 2
        let bytesPerFrame = Double(outputDims.width) * Double(outputDims.height) * 4.0
        let estimatedBufferBytes = estimatedFrames * bytesPerFrame

        let workerDivisor = UInt64(max(12, max(1, activeWorkerCount) * 6))
        let capBytes: UInt64 = isMacOS
            ? min(1024 * 1024 * 1024, physicalMemoryBytes / workerDivisor)
            : min(96 * 1024 * 1024, physicalMemoryBytes / 48)
        guard capBytes > 0 else { return false }
        return estimatedBufferBytes <= Double(capBytes)
    }
}
