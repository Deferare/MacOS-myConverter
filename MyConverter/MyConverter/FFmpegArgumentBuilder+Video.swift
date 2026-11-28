import Foundation

extension FFmpegArgumentBuilder {
    nonisolated private static let proresCodecs: Set<String> = [
        "prores",
        "prores_aw",
        "prores_ks"
    ]

    nonisolated static func makeVideoArguments(
        inputURL: URL,
        outputURL: URL,
        settings: VideoOutputSettings,
        videoCodec: String?,
        audioCodec: String?,
        availableMuxers: Set<String>? = nil
    ) -> [String] {
        if settings.containerFormat.usesGIFPalettePipeline {
            return makeGIFArguments(
                inputURL: inputURL,
                outputURL: outputURL,
                settings: settings
            )
        }

        var args = makeBaseArguments(inputURL: inputURL)
        args.append(contentsOf: ["-map", "0:V:0"])
        if settings.containerFormat.supportsAudioTrack {
            args.append(contentsOf: ["-map", "0:a:0?"])
        }
        args.append("-sn")

        if let videoCodec {
            args.append(contentsOf: ["-c:v", videoCodec])
        }

        let requiresYUV420P = shouldForceYUV420P(videoCodec: videoCodec)
        appendVideoEncodingArguments(
            &args,
            settings: settings,
            videoCodec: videoCodec,
            requiresYUV420P: requiresYUV420P
        )
        appendVideoAudioEncodingArguments(&args, settings: settings, audioCodec: audioCodec)

        if requiresYUV420P {
            args.append(contentsOf: ["-pix_fmt", "yuv420p"])
        }
        if settings.containerFormat.supportsFastStart {
            args.append(contentsOf: ["-movflags", "+faststart"])
        }
        let resolvedMuxer = resolveMuxer(
            preferred: settings.containerFormat.preferredFFmpegMuxer,
            required: settings.containerFormat.ffmpegRequiredMuxers,
            availableMuxers: availableMuxers
        )
        appendMuxerAndOutputArguments(
            &args,
            preferredMuxer: resolvedMuxer,
            outputURL: outputURL
        )

        return args
    }

    nonisolated private static func shouldForceYUV420P(videoCodec: String?) -> Bool {
        guard let codec = videoCodec?.lowercased() else { return true }
        return !proresCodecs.contains(codec)
    }

    nonisolated private static func appendVideoEncodingArguments(
        _ args: inout [String],
        settings: VideoOutputSettings,
        videoCodec: String?,
        requiresYUV420P: Bool
    ) {
        if let dimensions = settings.resolution, dimensions.width > 0, dimensions.height > 0 {
            let scaleFilter = requiresYUV420P
                ? "scale=w=\(dimensions.width):h=\(dimensions.height):force_original_aspect_ratio=decrease:force_divisible_by=2:flags=lanczos"
                : "scale=w=\(dimensions.width):h=\(dimensions.height):force_original_aspect_ratio=decrease:flags=lanczos"
            args.append(contentsOf: ["-vf", scaleFilter])
        } else if requiresYUV420P {
            args.append(contentsOf: ["-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2"])
        }

        if let fps = settings.frameRate, fps > 0 {
            args.append(contentsOf: ["-r", "\(fps)"])
        }

        if let videoBitRate = settings.videoBitRateKbps, videoBitRate > 0 {
            args.append(contentsOf: ["-b:v", "\(videoBitRate)k"])
        } else if let codec = videoCodec?.lowercased(), codec.hasSuffix("_videotoolbox") {
            // VideoToolbox defaults to a very low bitrate when neither -b:v nor -q:v is specified.
            args.append(contentsOf: ["-q:v", "65"])
        }

        if settings.useHEVCTag && settings.containerFormat.supportsHEVCTag {
            args.append(contentsOf: ["-tag:v", "hvc1"])
        }
    }

    nonisolated private static func appendVideoAudioEncodingArguments(
        _ args: inout [String],
        settings: VideoOutputSettings,
        audioCodec: String?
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
            audioBitRateKbps: settings.audioBitRateKbps
        )
    }

    nonisolated static func makeGIFPaletteGenerationArguments(
        inputURL: URL,
        paletteURL: URL,
        settings: VideoOutputSettings
    ) -> [String] {
        let baseFilter = makeGIFBaseFilter(settings: settings)
        let paletteFilter = baseFilter.map { "\($0),palettegen=stats_mode=diff" }
            ?? "palettegen=stats_mode=diff"

        var args = makeBaseArguments(inputURL: inputURL)
        args.append(contentsOf: [
            "-map", "0:V:0",
            "-an",
            "-sn",
            "-vf", paletteFilter,
            "-frames:v", "1",
            "-update", "1",
            "-f", "image2",
            paletteURL.path
        ])
        return args
    }

    nonisolated static func makeGIFPaletteUseArguments(
        inputURL: URL,
        paletteURL: URL,
        outputURL: URL,
        settings: VideoOutputSettings
    ) -> [String] {
        let baseFilter = makeGIFBaseFilter(settings: settings)
        let complexFilter = baseFilter.map {
            "[0:V:0]\($0)[v];[v][1:v]paletteuse=dither=sierra2_4a"
        } ?? "[0:V:0][1:v]paletteuse=dither=sierra2_4a"

        var args = makeBaseArguments(inputURL: inputURL)
        args.append(contentsOf: [
            "-i", paletteURL.path,
            "-an",
            "-sn",
            "-filter_complex", complexFilter,
            "-loop", "0"
        ])
        appendMuxerAndOutputArguments(&args, preferredMuxer: "gif", outputURL: outputURL)
        return args
    }

    nonisolated private static func makeGIFBaseFilter(settings: VideoOutputSettings) -> String? {
        var filterParts: [String] = []
        if let speed = settings.gifPlaybackSpeed,
           speed.isFinite,
           speed > 0,
           abs(speed - 1.0) > 0.0001 {
            filterParts.append("setpts=(PTS-STARTPTS)/\(speed)")
        }
        if let fps = settings.frameRate {
            filterParts.append("fps=\(max(1, fps))")
        }
        if let dimensions = settings.resolution, dimensions.width > 0, dimensions.height > 0 {
            filterParts.append("scale=\(dimensions.width):\(dimensions.height):force_original_aspect_ratio=decrease:flags=lanczos")
        }

        return filterParts.isEmpty ? nil : filterParts.joined(separator: ",")
    }

    nonisolated private static func makeGIFArguments(
        inputURL: URL,
        outputURL: URL,
        settings: VideoOutputSettings
    ) -> [String] {
        let baseFilter = makeGIFBaseFilter(settings: settings) ?? "null"
        let complexFilter = "[0:V:0]\(baseFilter),split[v0][v1];[v0]palettegen=stats_mode=diff[p];[v1][p]paletteuse=dither=sierra2_4a"

        var args = makeBaseArguments(inputURL: inputURL)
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
