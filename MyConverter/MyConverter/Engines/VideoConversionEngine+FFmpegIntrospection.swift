import Foundation

extension VideoConversionEngine {
    nonisolated static func inspectFFmpeg(using runtime: any FFmpegRuntime) throws -> FFmpegIntrospection {
        let cacheKey = runtime.cacheIdentity
        return try InFlightOperationSupport.loadCachedGroupedValue(
            using: ffmpegIntrospectionCache,
            cachedValue: { $0.cache[cacheKey] },
            existingInFlight: { $0.inFlight[cacheKey] },
            storeInFlight: { $0.inFlight[cacheKey] = $1 },
            missingResultError: ConversionError.ffmpegFailed(
                -1,
                "FFmpeg introspection did not produce a result."
            ),
            build: {
                try FFmpegParsingSupport.loadOrBuildIntrospection(
                    scope: "video",
                    runtime: runtime
                ) {
                    try buildFFmpegIntrospection(using: runtime)
                }
            },
            storeCachedValue: { $0.cache[cacheKey] = $1 }
        )
    }

    nonisolated static func buildFFmpegIntrospection(using runtime: any FFmpegRuntime) throws -> FFmpegIntrospection {
        let encodersOutput: String
        let muxersOutput: String
        #if os(macOS)
        let group = DispatchGroup()
        nonisolated(unsafe) var encodersResult: Result<String, Error> = .failure(ConversionError.ffmpegFailed(-1, "Missing encoders output"))
        nonisolated(unsafe) var muxersResult: Result<String, Error> = .failure(ConversionError.ffmpegFailed(-1, "Missing muxers output"))
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            encodersResult = Result {
                try FFmpegParsingSupport.runCommandOutput(
                    runtime: runtime,
                    arguments: ["-hide_banner", "-encoders"],
                    makeError: ConversionError.ffmpegFailed
                )
            }
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            muxersResult = Result {
                try FFmpegParsingSupport.runCommandOutput(
                    runtime: runtime,
                    arguments: ["-hide_banner", "-muxers"],
                    makeError: ConversionError.ffmpegFailed
                )
            }
        }
        group.wait()
        encodersOutput = try encodersResult.get()
        muxersOutput = try muxersResult.get()
        #else
        encodersOutput = try FFmpegParsingSupport.runCommandOutput(
            runtime: runtime,
            arguments: ["-hide_banner", "-encoders"],
            makeError: ConversionError.ffmpegFailed
        )
        muxersOutput = try FFmpegParsingSupport.runCommandOutput(
            runtime: runtime,
            arguments: ["-hide_banner", "-muxers"],
            makeError: ConversionError.ffmpegFailed
        )
        #endif

        let videoEncoders = FFmpegParsingSupport.parseEncoders(from: encodersOutput, mediaFlag: "V")
        let audioEncoders = FFmpegParsingSupport.parseEncoders(from: encodersOutput, mediaFlag: "A")
        let muxerDescriptors = FFmpegParsingSupport.parseMuxerDescriptors(
            from: muxersOutput,
            lowercaseDescription: true
        )
        let muxerExtensions = FFmpegParsingSupport.collectMuxerExtensions(
            runtime: runtime,
            muxerDescriptors: muxerDescriptors,
            maxTokenLength: nil,
            shouldInclude: { descriptor in
                isLikelyVideoMuxer(descriptor) || isLikelyAudioMuxer(descriptor)
            },
            fallbackExtension: { descriptor in
                if VideoFormatOption.isLikelyVideoFileExtension(descriptor.name) ||
                    AudioFormatOption.isLikelyAudioFileExtension(descriptor.name) {
                    return descriptor.name
                }
                return nil
            }
        )

        return FFmpegIntrospection(
            videoEncoders: videoEncoders,
            audioEncoders: audioEncoders,
            muxers: Set(muxerDescriptors.map(\.name)),
            muxerExtensions: muxerExtensions
        )
    }
}

// MARK: - FFmpegFormatSupport

extension VideoConversionEngine {
    nonisolated static func isFFmpegFormatSupported(_ format: VideoFormatOption, introspection: FFmpegIntrospection) -> Bool {
        if format.ffmpegRequiredMuxers.isEmpty {
            return format.avFileType != nil
        }

        let hasMuxer = format.ffmpegRequiredMuxers.contains(where: { introspection.muxers.contains($0) })
        guard hasMuxer else { return false }
        guard hasCompatibleVideoEncoder(format, introspection: introspection) else { return false }
        return hasCompatibleAudioEncoder(for: format, introspection: introspection)
    }

    nonisolated static func isFFmpegAudioFormatSupported(_ format: AudioFormatOption, introspection: FFmpegIntrospection) -> Bool {
        if format.ffmpegRequiredMuxers.isEmpty {
            return hasCompatibleAudioEncoder(format, introspection: introspection)
        }

        let hasMuxer = format.ffmpegRequiredMuxers.contains(where: { introspection.muxers.contains($0) })
        guard hasMuxer else { return false }
        return hasCompatibleAudioEncoder(format, introspection: introspection)
    }

    nonisolated static func ffmpegDiscoveredFormats(from introspection: FFmpegIntrospection) -> [VideoFormatOption] {
        VideoFormatOption.deduplicatedAndSorted(
            FFmpegParsingSupport.discoveredFormats(
                from: introspection,
                includeExtension: VideoFormatOption.isLikelyVideoFileExtension(_:),
                makeFormat: VideoFormatOption.fromFFmpegExtension(_:muxer:)
            )
        )
    }

    nonisolated static func ffmpegDiscoveredAudioFormats(from introspection: FFmpegIntrospection) -> [AudioFormatOption] {
        AudioFormatOption.deduplicatedAndSorted(
            FFmpegParsingSupport.discoveredFormats(
                from: introspection,
                includeExtension: AudioFormatOption.isLikelyAudioFileExtension(_:),
                makeFormat: AudioFormatOption.fromFFmpegExtension(_:muxer:)
            )
        )
    }

    nonisolated static func hasCompatibleAudioEncoder(_ format: AudioFormatOption, introspection: FFmpegIntrospection) -> Bool {
        AudioEncoderOption.allCases.contains { option in
            guard option != .auto else { return false }
            guard option.isCompatible(with: format) else { return false }
            return option.codecCandidates(for: format).contains(where: { introspection.audioEncoders.contains($0) })
        }
    }

    nonisolated static func hasCompatibleVideoEncoder(_ format: VideoFormatOption, introspection: FFmpegIntrospection) -> Bool {
        if !format.supportsVideoEncoderSelection {
            if format.usesGIFPalettePipeline {
                return introspection.videoEncoders.contains("gif")
            }
            return format.allowsFFmpegAutomaticVideoCodec
        }

        return VideoEncoderOption.allCases.contains { option in
            guard option != .auto else { return false }
            guard option.isCompatible(with: format) else { return false }
            return option.codecCandidates.contains(where: { introspection.videoEncoders.contains($0) })
        }
    }

    nonisolated static func hasCompatibleAudioEncoder(for format: VideoFormatOption, introspection: FFmpegIntrospection) -> Bool {
        guard format.supportsAudioTrack else { return true }

        return AudioEncoderOption.allCases.contains { option in
            guard option != .auto else { return false }
            guard option.isCompatible(with: format) else { return false }
            return option.codecCandidates.contains(where: { introspection.audioEncoders.contains($0) })
        }
    }

    nonisolated private static let excludedUtilityAndRawMuxers: Set<String> = [
        "null", "ffmetadata", "rawvideo", "yuv4mpegpipe", "h264", "hevc", "m4v",
        "mpeg1video", "mpeg2video", "mjpeg", "mpjpeg", "dv", "svcd", "vcd", "dvd",
        "psp", "swf", "avm2", "image2", "image2pipe", "framecrc", "framemd5",
        "hash", "md5", "crc", "streamhash", "uncodedframecrc", "tee", "segment",
        "stream_segment", "ssegment", "hls", "dash", "rtp", "rtsp", "fifo",
        "srt", "ass", "webvtt", "lrc", "ttml", "jacosub", "microdvd", "scc", "sup",
        "avif", "webp", "apng", "ico", "fits"
    ]

    nonisolated static func isLikelyVideoMuxer(_ descriptor: FFmpegMuxerDescriptor) -> Bool {
        let name = descriptor.name.lowercased()
        guard !excludedUtilityAndRawMuxers.contains(name) else { return false }

        let explicitVideoMuxers: Set<String> = [
            "3gp", "3g2", "avi", "flv", "f4v", "gif", "ipod", "matroska", "mov",
            "mp4", "mpeg", "mpegts", "ogg", "ogv", "webm"
        ]
        return explicitVideoMuxers.contains(name)
    }

    nonisolated static func isLikelyAudioMuxer(_ descriptor: FFmpegMuxerDescriptor) -> Bool {
        let name = descriptor.name.lowercased()
        guard !excludedUtilityAndRawMuxers.contains(name) else { return false }

        let explicitAudioMuxers: Set<String> = [
            "aac", "ac3", "adts", "aiff", "caf", "eac3", "flac", "ipod",
            "matroska", "mp3", "ogg", "oga", "opus", "wav", "webm"
        ]
        return explicitAudioMuxers.contains(name)
    }
}

// MARK: - FFmpegCodecSupport

extension VideoConversionEngine {
    nonisolated static func codecCandidates(
        availableCodecs: [String],
        allowAutomatic: Bool
    ) -> [String?] {
        if availableCodecs.isEmpty {
            return allowAutomatic ? [nil] : []
        }
        return availableCodecs.map(Optional.init)
    }

    nonisolated static func codecPairs(
        videoCodecs: [String?],
        audioCodecs: [String?]
    ) -> [(video: String?, audio: String?)] {
        var pairs: [(video: String?, audio: String?)] = []
        pairs.reserveCapacity(videoCodecs.count * audioCodecs.count)

        for videoCodec in videoCodecs {
            for audioCodec in audioCodecs {
                pairs.append((video: videoCodec, audio: audioCodec))
            }
        }

        return pairs
    }

    nonisolated static func audioCodecPairs(_ audioCodecs: [String?]) -> [(video: String?, audio: String?)] {
        audioCodecs.map { (video: nil, audio: $0) }
    }
}
