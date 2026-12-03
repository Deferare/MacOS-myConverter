import Foundation

extension FFmpegArgumentBuilder {
    nonisolated private static let highBitDepthOrAlphaCapableCodecs: Set<String> = [
        "prores",
        "prores_aw",
        "prores_ks",
        "prores_videotoolbox",
        "hevc_videotoolbox",
        "libx265",
        "libsvtav1",
        "libaom-av1",
        "librav1e",
        "libvpx-vp9",
        "vp9"
    ]

    nonisolated enum HDRToSDRToneMapMode: Equatable, Sendable {
        case videoToolbox
        case softwareZScale
        case none
    }

    nonisolated enum SubtitleHandlingMode: Equatable, Sendable {
        case copy
        case transcodeSRT
        case strip
    }

    nonisolated static func makeVideoArguments(
        inputURL: URL,
        outputURL: URL,
        settings: VideoOutputSettings,
        videoCodec: String?,
        audioCodec: String?,
        availableMuxers: Set<String>? = nil,
        sourceMetadata: FFmpegSourceStreamMetadata? = nil,
        toneMapMode: HDRToSDRToneMapMode = .videoToolbox,
        subtitleMode: SubtitleHandlingMode = .copy,
        secondaryAudioInputURL: URL? = nil,
        hardwareDecodeMode: FFmpegVideoEncodingSupport.VideoToolboxHardwareDecodeMode? = nil
    ) -> [String] {
        if settings.containerFormat.usesGIFPalettePipeline {
            let useGIFHardwareDecode = hardwareDecodeMode != .disabled
                && sourceMetadata?.hasAlpha != true
                && FFmpegVideoEncodingSupport.supportsVideoToolboxHardwareDecode(
                    sourceVideoCodec: sourceMetadata?.videoCodec
                )
            return makeGIFArguments(
                inputURL: inputURL,
                outputURL: outputURL,
                settings: settings,
                sourceMetadata: sourceMetadata,
                toneMapHDRToSDR: toneMapMode != .none,
                useHardwareDecode: useGIFHardwareDecode
            )
        }

        let resolvedMuxer = resolveMuxer(
            preferred: settings.containerFormat.preferredFFmpegMuxer,
            required: settings.containerFormat.ffmpegRequiredMuxers,
            availableMuxers: availableMuxers
        )
        let isVideoStreamCopy = videoCodec?.lowercased() == "copy"
        let isAudioStreamCopy = audioCodec?.lowercased() == "copy"
        let normalizedVideoCodec = videoCodec?.lowercased()
        let sourceIsHDR = sourceMetadata?.isHDR == true
        let preservesHEVCAlpha = !isVideoStreamCopy
            && sourceMetadata?.hasAlpha == true
            && normalizedVideoCodec == "hevc_videotoolbox"
            && resolvedMuxer?.lowercased() == "mov"
        let preservesHDR = !isVideoStreamCopy
            && !preservesHEVCAlpha
            && sourceIsHDR
            && FFmpegVideoEncodingSupport.encoderSupportsHDRPreservation(videoCodec)
        let preservesTenBit = !isVideoStreamCopy
            && !preservesHEVCAlpha
            && (preservesHDR
                || (sourceMetadata?.isTenBit == true
                    && FFmpegVideoEncodingSupport.encoderSupportsHDRPreservation(videoCodec)))
        let effectiveToneMapMode: HDRToSDRToneMapMode = (!isVideoStreamCopy && !preservesHEVCAlpha && sourceIsHDR && !preservesHDR)
            ? toneMapMode
            : .none
        let usesToneMapToSDR = effectiveToneMapMode != .none
        let requiresYUV420P = !isVideoStreamCopy && shouldForceYUV420P(
            videoCodec: videoCodec,
            preservesTenBit: preservesTenBit,
            preservesAlpha: preservesHEVCAlpha
        )
        let requiresEvenDimensions = requiresYUV420P || preservesHEVCAlpha
        let effectiveResolution = resolvedCPUTargetResolution(
            settings: settings,
            videoCodec: videoCodec,
            sourceMetadata: sourceMetadata
        )
        let usesCPUScaleFilter = !isVideoStreamCopy
            && effectiveToneMapMode == .none
            && (effectiveResolution != nil || (requiresEvenDimensions && sourceMetadata?.hasEvenDimensions != true))

        let resolvedHardwareDecodeMode = hardwareDecodeMode
            ?? FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: sourceMetadata,
                videoCodec: videoCodec,
                usesCPUScaleFilter: usesCPUScaleFilter,
                usesVideoToolboxToneMap: effectiveToneMapMode == .videoToolbox,
                usesSoftwareToneMap: effectiveToneMapMode == .softwareZScale,
                preservesTenBit: preservesTenBit,
                resolvedMuxer: resolvedMuxer
            )
        let usesZeroCopyHardwareFrames = resolvedHardwareDecodeMode == .zeroCopy
        let toneMapOutputPixelFormat = (normalizedVideoCodec?.hasSuffix("_videotoolbox") == true)
            ? "nv12"
            : "yuv420p"

        var args: [String] = [
            "-y",
            "-progress", "pipe:1",
            "-nostats"
        ]
        args.append(contentsOf: FFmpegExecutionBudget.filterThreadArguments)
        args.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        switch resolvedHardwareDecodeMode {
        case .zeroCopy:
            args.append(contentsOf: [
                "-hwaccel", "videotoolbox",
                "-hwaccel_output_format", "videotoolbox_vld"
            ])
        case .hardwareToSystemMemory:
            args.append(contentsOf: ["-hwaccel", "videotoolbox"])
            if effectiveToneMapMode == .videoToolbox {
                args.append(contentsOf: [
                    "-init_hw_device", "videotoolbox=vt",
                    "-filter_hw_device", "vt"
                ])
            }
        case .disabled:
            if effectiveToneMapMode == .videoToolbox {
                args.append(contentsOf: [
                    "-init_hw_device", "videotoolbox=vt",
                    "-filter_hw_device", "vt"
                ])
            }
        }
        args.append(contentsOf: ["-i", inputURL.path(percentEncoded: false)])
        if let secondaryAudioInputURL {
            args.append(contentsOf: ["-i", secondaryAudioInputURL.path(percentEncoded: false)])
        }
        args.append(contentsOf: FFmpegExecutionBudget.threadArguments)

        let auxiliaryInputIndex = secondaryAudioInputURL == nil ? 0 : 1
        args.append(contentsOf: ["-map", "0:V:0"])
        if settings.containerFormat.supportsAudioTrack {
            args.append(contentsOf: ["-map", "\(auxiliaryInputIndex):a?"])
        }
        if resolvedMuxer?.lowercased() == "matroska" {
            switch subtitleMode {
            case .copy:
                args.append(contentsOf: ["-map", "\(auxiliaryInputIndex):s?", "-c:s", "copy"])
            case .transcodeSRT:
                args.append(contentsOf: ["-map", "\(auxiliaryInputIndex):s?", "-c:s", "srt"])
            case .strip:
                args.append("-sn")
            }
        } else {
            args.append("-sn")
        }
        args.append(contentsOf: ["-map_metadata", "\(auxiliaryInputIndex)"])

        if let videoCodec {
            args.append(contentsOf: ["-c:v", videoCodec])
        }

        if isVideoStreamCopy {
            if settings.containerFormat.supportsHEVCTag &&
                FFmpegVideoEncodingSupport.shouldApplyHEVCTagForStreamCopy(
                    sourceVideoCodec: sourceMetadata?.videoCodec,
                    resolvedMuxer: resolvedMuxer
                ) {
                args.append(contentsOf: ["-tag:v", "hvc1"])
            }
        } else {
            appendVideoEncodingArguments(
                &args,
                settings: settings,
                videoCodec: videoCodec,
                requiresEvenDimensions: requiresEvenDimensions,
                effectiveResolution: effectiveResolution,
                sourceMetadata: sourceMetadata,
                preservesTenBit: preservesTenBit,
                preservesHEVCAlpha: preservesHEVCAlpha,
                toneMapMode: effectiveToneMapMode,
                usesZeroCopyHardwareFrames: usesZeroCopyHardwareFrames,
                toneMapOutputPixelFormat: toneMapOutputPixelFormat
            )
        }

        if isAudioStreamCopy {
            if !settings.containerFormat.supportsAudioTrack {
                args.append("-an")
            } else {
                args.append(contentsOf: ["-c:a", "copy"])
            }
        } else {
            appendVideoAudioEncodingArguments(
                &args,
                settings: settings,
                audioCodec: audioCodec,
                sourceChannelCount: sourceMetadata?.audioChannelCount,
                sourceSampleFormat: sourceMetadata?.audioSampleFormat,
                sourceSampleRate: sourceMetadata?.audioSampleRateHz,
                sourceAudioBitRateKbps: sourceMetadata?.audioBitRateKbps,
                sourceAudioCodec: sourceMetadata?.audioCodec
            )
        }

        if !isVideoStreamCopy {
            let preservesProResAlpha = sourceMetadata?.hasAlpha == true
                && (normalizedVideoCodec == "prores_videotoolbox"
                    || normalizedVideoCodec == "prores_ks"
                    || normalizedVideoCodec == "prores_aw"
                    || normalizedVideoCodec == "prores")
            let keepsHardwarePixelFormat = usesZeroCopyHardwareFrames && effectiveToneMapMode == .none
            if preservesProResAlpha {
                let alphaPixFmt = normalizedVideoCodec == "prores_videotoolbox" ? "bgra" : "yuva444p10le"
                args.append(contentsOf: ["-pix_fmt", alphaPixFmt])
            } else if preservesHEVCAlpha {
                args.append(contentsOf: ["-pix_fmt", "bgra"])
            } else if preservesHDR {
                if !keepsHardwarePixelFormat,
                   let hdrPixFmt = FFmpegVideoEncodingSupport.tenBitHDRPixelFormat(forVideoCodec: videoCodec) {
                    args.append(contentsOf: ["-pix_fmt", hdrPixFmt])
                }
                appendHDRColorMetadataArguments(&args, sourceMetadata: sourceMetadata)
            } else if usesToneMapToSDR {
                let effectiveSDRPixFmt = effectiveToneMapMode == .videoToolbox ? toneMapOutputPixelFormat : "yuv420p"
                args.append(contentsOf: [
                    "-pix_fmt", effectiveSDRPixFmt,
                    "-color_primaries", "bt709",
                    "-color_trc", "bt709",
                    "-colorspace", "bt709"
                ])
            } else {
                if !keepsHardwarePixelFormat {
                    if preservesTenBit,
                       let tenBitPixFmt = FFmpegVideoEncodingSupport.tenBitHDRPixelFormat(forVideoCodec: videoCodec) {
                        args.append(contentsOf: ["-pix_fmt", tenBitPixFmt])
                    } else if requiresYUV420P {
                        args.append(contentsOf: ["-pix_fmt", "yuv420p"])
                    }
                }
                let isLegacyMPEGCodec = normalizedVideoCodec == "mpeg4" || normalizedVideoCodec == "mpeg2video"
                if !sourceIsHDR && !isLegacyMPEGCodec {
                    appendSDRColorMetadataArguments(&args, sourceMetadata: sourceMetadata)
                }
            }
        }

        if settings.containerFormat.supportsFastStart {
            args.append(contentsOf: ["-movflags", "+faststart"])
        }
        appendMuxerAndOutputArguments(
            &args,
            preferredMuxer: resolvedMuxer,
            outputURL: outputURL
        )

        return args
    }

    nonisolated private static func resolvedCPUTargetResolution(
        settings: VideoOutputSettings,
        videoCodec: String?,
        sourceMetadata: FFmpegSourceStreamMetadata?
    ) -> (width: Int, height: Int)? {
        if let dimensions = settings.resolution, dimensions.width > 0, dimensions.height > 0 {
            guard FFmpegVideoEncodingSupport.needsDownscale(
                sourceMetadata: sourceMetadata,
                targetResolution: dimensions
            ) else {
                return nil
            }
            return dimensions
        }
        if videoCodec?.lowercased() == "mpeg2video",
           let srcW = sourceMetadata?.width,
           let srcH = sourceMetadata?.height,
           max(srcW, srcH) > 1920 || min(srcW, srcH) > 1080 {
            return (width: 1920, height: 1080)
        }
        return nil
    }

    nonisolated private static func shouldForceYUV420P(
        videoCodec: String?,
        preservesTenBit: Bool = false,
        preservesAlpha: Bool = false
    ) -> Bool {
        guard let codec = videoCodec?.lowercased() else { return true }
        if codec == "hevc_videotoolbox" {
            return !preservesTenBit && !preservesAlpha
        }
        return !highBitDepthOrAlphaCapableCodecs.contains(codec)
    }

    nonisolated private static func appendHDRColorMetadataArguments(
        _ args: inout [String],
        sourceMetadata: FFmpegSourceStreamMetadata?
    ) {
        let primaries = sourceMetadata?.colorPrimaries ?? "bt2020"
        let transfer = sourceMetadata?.colorTransfer ?? "arib-std-b67"
        let matrix = sourceMetadata?.colorSpace ?? "bt2020nc"
        args.append(contentsOf: [
            "-color_primaries", primaries,
            "-color_trc", transfer,
            "-colorspace", matrix
        ])
        if let range = sourceMetadata?.colorRange {
            args.append(contentsOf: ["-color_range", range])
        }
    }

    nonisolated private static func appendSDRColorMetadataArguments(
        _ args: inout [String],
        sourceMetadata: FFmpegSourceStreamMetadata?
    ) {
        guard let sourceMetadata else { return }
        if let primaries = sourceMetadata.colorPrimaries {
            args.append(contentsOf: ["-color_primaries", primaries])
        }
        if let transfer = sourceMetadata.colorTransfer {
            args.append(contentsOf: ["-color_trc", transfer])
        }
        if let matrix = sourceMetadata.colorSpace {
            args.append(contentsOf: ["-colorspace", matrix])
        }
        if let range = sourceMetadata.colorRange {
            args.append(contentsOf: ["-color_range", range])
        }
    }

    nonisolated private static func appendVideoEncodingArguments(
        _ args: inout [String],
        settings: VideoOutputSettings,
        videoCodec: String?,
        requiresEvenDimensions: Bool,
        effectiveResolution: (width: Int, height: Int)?,
        sourceMetadata: FFmpegSourceStreamMetadata?,
        preservesTenBit: Bool,
        preservesHEVCAlpha: Bool,
        toneMapMode: HDRToSDRToneMapMode,
        usesZeroCopyHardwareFrames: Bool,
        toneMapOutputPixelFormat: String
    ) {
        var filterParts: [String] = []
        let normalizedCodec = videoCodec?.lowercased()
        switch toneMapMode {
        case .videoToolbox:
            filterParts.append(
                FFmpegVideoEncodingSupport.makeVideoToolboxToneMapFilter(
                    sourceMetadata: sourceMetadata,
                    targetResolution: settings.resolution,
                    expectsHardwareFrames: usesZeroCopyHardwareFrames,
                    outputPixelFormat: toneMapOutputPixelFormat
                )
            )
        case .softwareZScale:
            filterParts.append(
                FFmpegVideoEncodingSupport.makeSoftwareToneMapFilter(
                    sourceMetadata: sourceMetadata,
                    targetResolution: settings.resolution
                )
            )
        case .none:
            if let dimensions = effectiveResolution {
                let longEdge = max(dimensions.width, dimensions.height)
                let shortEdge = min(dimensions.width, dimensions.height)
                let widthExpr = "if(gte(iw,ih),min(iw,\(longEdge)),min(iw,\(shortEdge)))"
                let heightExpr = "if(gte(iw,ih),min(ih,\(shortEdge)),min(ih,\(longEdge)))"
                let scaleFilter = requiresEvenDimensions
                    ? "scale=w='\(widthExpr)':h='\(heightExpr)':force_original_aspect_ratio=decrease:force_divisible_by=2:flags=lanczos"
                    : "scale=w='\(widthExpr)':h='\(heightExpr)':force_original_aspect_ratio=decrease:flags=lanczos"
                filterParts.append(scaleFilter)
            } else if requiresEvenDimensions && sourceMetadata?.hasEvenDimensions != true {
                filterParts.append("scale=w='max(2,trunc(iw/2)*2)':h='max(2,trunc(ih/2)*2)'")
            }
        }

        let requiresStandardCFR = normalizedCodec == "mpeg4" || normalizedCodec == "mpeg2video"
        if let fps = settings.frameRate, fps > 0 {
            filterParts.append("fps=\(fps)")
        } else if requiresStandardCFR {
            // MPEG-4 Part 2 rejects timebase denominators > 65535 (common in iPhone VFR MOV/MP4),
            // and MPEG-2 strictly requires standard broadcast frame rates.
            let targetFPS = resolvedLegacyMPEGFrameRate(from: sourceMetadata?.frameRate)
            filterParts.append("fps=\(targetFPS)")
        }

        if !filterParts.isEmpty {
            args.append(contentsOf: ["-vf", filterParts.joined(separator: ",")])
        }

        if let videoBitRate = settings.videoBitRateKbps, videoBitRate > 0 {
            args.append(contentsOf: ["-b:v", "\(videoBitRate)k"])
            args.append(
                contentsOf: FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                    forVideoCodec: videoCodec,
                    preserveTenBitHDR: preservesTenBit,
                    targetResolution: settings.resolution,
                    sourceMetadata: sourceMetadata
                )
            )
        } else {
            args.append(
                contentsOf: FFmpegVideoEncodingSupport.qualityArguments(
                    forVideoCodec: videoCodec,
                    preset: settings.videoQuality,
                    preserveTenBitHDR: preservesTenBit,
                    targetResolution: settings.resolution,
                    targetFrameRate: settings.frameRate,
                    sourceMetadata: sourceMetadata
                )
            )
        }

        if preservesHEVCAlpha {
            let alphaQuality = String(
                format: "%.2f",
                FFmpegVideoEncodingSupport.hevcAlphaQuality(for: settings.videoQuality)
            )
            args.append(contentsOf: ["-alpha_quality", alphaQuality])
        }

        let codecUsesHEVC = normalizedCodec == "hevc_videotoolbox" || normalizedCodec == "libx265"
        if (settings.useHEVCTag || codecUsesHEVC) && settings.containerFormat.supportsHEVCTag {
            args.append(contentsOf: ["-tag:v", "hvc1"])
        }
    }

    nonisolated private static func resolvedLegacyMPEGFrameRate(from sourceFPS: Double?) -> Int {
        guard let sourceFPS, sourceFPS.isFinite, sourceFPS > 0 else {
            return 30
        }
        let standardRates = [24, 25, 30, 50, 60]
        return standardRates.min(by: { abs(Double($0) - sourceFPS) < abs(Double($1) - sourceFPS) }) ?? 30
    }

    nonisolated private static func appendVideoAudioEncodingArguments(
        _ args: inout [String],
        settings: VideoOutputSettings,
        audioCodec: String?,
        sourceChannelCount: Int?,
        sourceSampleFormat: String?,
        sourceSampleRate: Int?,
        sourceAudioBitRateKbps: Double?,
        sourceAudioCodec: String?
    ) {
        if !settings.containerFormat.supportsAudioTrack {
            args.append("-an")
            return
        }

        appendSharedAudioEncodingArguments(
            &args,
            audioCodec: audioCodec,
            sampleRate: settings.sampleRate,
            channels: settings.audioChannels,
            audioBitRateKbps: settings.audioBitRateKbps,
            sourceChannelCount: sourceChannelCount,
            sourceSampleFormat: sourceSampleFormat,
            sourceSampleRate: sourceSampleRate,
            sourceAudioBitRateKbps: sourceAudioBitRateKbps,
            sourceAudioCodec: sourceAudioCodec
        )
    }

    nonisolated static func makeGIFPaletteGenerationArguments(
        inputURL: URL,
        paletteURL: URL,
        settings: VideoOutputSettings,
        sourceMetadata: FFmpegSourceStreamMetadata? = nil,
        toneMapHDRToSDR: Bool = false,
        useHardwareDecode: Bool = false
    ) -> [String] {
        let baseFilter = makeGIFBaseFilter(
            settings: settings,
            sourceMetadata: sourceMetadata,
            toneMapHDRToSDR: toneMapHDRToSDR
        )
        let paletteFilter = baseFilter.map { "\($0),palettegen=stats_mode=diff" }
            ?? "palettegen=stats_mode=diff"

        var args = [
            "-y",
            "-progress", "pipe:1",
            "-nostats"
        ]
        args.append(contentsOf: FFmpegExecutionBudget.filterThreadArguments)
        args.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        if useHardwareDecode {
            args.append(contentsOf: ["-hwaccel", "videotoolbox"])
        }
        args.append(contentsOf: ["-i", inputURL.path(percentEncoded: false)])
        args.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        args.append(contentsOf: [
            "-map", "0:V:0",
            "-an",
            "-sn",
            "-vf", paletteFilter,
            "-frames:v", "1",
            "-update", "1",
            "-f", "image2",
            paletteURL.path(percentEncoded: false)
        ])
        return args
    }

    nonisolated static func makeGIFPaletteUseArguments(
        inputURL: URL,
        paletteURL: URL,
        outputURL: URL,
        settings: VideoOutputSettings,
        sourceMetadata: FFmpegSourceStreamMetadata? = nil,
        toneMapHDRToSDR: Bool = false,
        useHardwareDecode: Bool = false
    ) -> [String] {
        let baseFilter = makeGIFBaseFilter(
            settings: settings,
            sourceMetadata: sourceMetadata,
            toneMapHDRToSDR: toneMapHDRToSDR
        )
        let complexFilter = baseFilter.map {
            "[0:V:0]\($0)[v];[v][1:v]paletteuse=dither=sierra2_4a:diff_mode=rectangle"
        } ?? "[0:V:0][1:v]paletteuse=dither=sierra2_4a:diff_mode=rectangle"

        var args = [
            "-y",
            "-progress", "pipe:1",
            "-nostats"
        ]
        args.append(contentsOf: FFmpegExecutionBudget.filterThreadArguments)
        args.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        if useHardwareDecode {
            args.append(contentsOf: ["-hwaccel", "videotoolbox"])
        }
        args.append(contentsOf: [
            "-i", inputURL.path(percentEncoded: false),
            "-i", paletteURL.path(percentEncoded: false)
        ])
        args.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        args.append(contentsOf: [
            "-an",
            "-sn",
            "-filter_complex", complexFilter,
            "-loop", "0"
        ])
        appendMuxerAndOutputArguments(&args, preferredMuxer: "gif", outputURL: outputURL)
        return args
    }

    nonisolated private static func makeGIFBaseFilter(
        settings: VideoOutputSettings,
        sourceMetadata: FFmpegSourceStreamMetadata? = nil,
        toneMapHDRToSDR: Bool = false
    ) -> String? {
        var filterParts: [String] = []
        if let speed = settings.gifPlaybackSpeed,
           speed.isFinite,
           speed > 0,
           abs(speed - 1.0) > 0.0001 {
            filterParts.append("setpts=(PTS-STARTPTS)/\(speed)")
        }
        if let fps = settings.frameRate {
            filterParts.append("fps=\(max(1, min(fps, 50)))")
        } else if (sourceMetadata?.frameRate ?? 30.0) > 20.0 {
            // GIF frame delays use 10ms ticks and degrade above ~20fps; cap Original high-FPS sources.
            filterParts.append("fps=20")
        }
        let resolvedDimensions = settings.resolution ?? (width: 1920, height: 1920)
        let needsEvenGIFDimensions = toneMapHDRToSDR && sourceMetadata?.isHDR == true
        if resolvedDimensions.width > 0, resolvedDimensions.height > 0 {
            let longEdge = max(resolvedDimensions.width, resolvedDimensions.height)
            let shortEdge = min(resolvedDimensions.width, resolvedDimensions.height)
            let widthExpr = "if(gte(iw,ih),min(iw,\(longEdge)),min(iw,\(shortEdge)))"
            let heightExpr = "if(gte(iw,ih),min(ih,\(shortEdge)),min(ih,\(longEdge)))"
            let divisibleClause = needsEvenGIFDimensions ? ":force_divisible_by=2" : ""
            filterParts.append("scale=w='\(widthExpr)':h='\(heightExpr)':force_original_aspect_ratio=decrease\(divisibleClause):flags=lanczos")
        }
        if needsEvenGIFDimensions {
            filterParts.append(FFmpegVideoEncodingSupport.makeSoftwareHDRToSDRToneMapChain(sourceMetadata: sourceMetadata))
        }

        return filterParts.isEmpty ? nil : filterParts.joined(separator: ",")
    }

    nonisolated static func makeGIFArguments(
        inputURL: URL,
        outputURL: URL,
        settings: VideoOutputSettings,
        sourceMetadata: FFmpegSourceStreamMetadata? = nil,
        toneMapHDRToSDR: Bool = false,
        useHardwareDecode: Bool = false
    ) -> [String] {
        let baseFilter = makeGIFBaseFilter(
            settings: settings,
            sourceMetadata: sourceMetadata,
            toneMapHDRToSDR: toneMapHDRToSDR
        ) ?? "null"
        let complexFilter = "[0:V:0]\(baseFilter),split[v0][v1];[v0]palettegen=stats_mode=diff[p];[v1][p]paletteuse=dither=sierra2_4a:diff_mode=rectangle"

        var args = [
            "-y",
            "-progress", "pipe:1",
            "-nostats"
        ]
        args.append(contentsOf: FFmpegExecutionBudget.filterThreadArguments)
        args.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        if useHardwareDecode {
            args.append(contentsOf: ["-hwaccel", "videotoolbox"])
        }
        args.append(contentsOf: ["-i", inputURL.path(percentEncoded: false)])
        args.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        args.append(contentsOf: [
            "-an",
            "-sn",
            "-filter_complex", complexFilter,
            "-loop", "0"
        ])
        appendMuxerAndOutputArguments(&args, preferredMuxer: "gif", outputURL: outputURL)
        return args
    }
}
