import Foundation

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
