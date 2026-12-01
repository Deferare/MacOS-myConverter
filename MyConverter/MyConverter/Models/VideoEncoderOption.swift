enum VideoEncoderOption: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto"
    case h265CPU = "H.265(CPU)"
    case h265GPU = "H.265(GPU)"
    case h264CPU = "H.264(CPU)"
    case h264GPU = "H.264(GPU)"
    case av1CPU = "AV1(CPU)"
    case vp9CPU = "VP9(CPU)"
    case vp8CPU = "VP8(CPU)"
    case mpeg4CPU = "MPEG-4(CPU)"
    case mpeg2CPU = "MPEG-2(CPU)"
    case proresGPU = "ProRes(GPU)"
    case proresCPU = "ProRes(CPU)"

    nonisolated var id: String { rawValue }

    nonisolated var codecCandidates: [String] {
        profile.codecCandidates
    }

    nonisolated var usesHEVCCodec: Bool {
        profile.usesHEVCCodec
    }

    nonisolated var supportsVideoBitRate: Bool {
        profile.supportsVideoBitRate
    }

    nonisolated func isCompatible(with format: VideoFormatOption) -> Bool {
        if !format.supportsVideoEncoderSelection {
            return self == .auto
        }

        return profile.isCompatible(format)
    }
}

// MARK: - Profiles

enum VideoEncoderOptionProfileCatalog {
    struct Profile: Sendable {
        let codecCandidates: [String]
        let usesHEVCCodec: Bool
        let supportsVideoBitRate: Bool
        let isCompatible: @Sendable (VideoFormatOption) -> Bool
    }

    nonisolated static let profiles: [VideoEncoderOption: Profile] = [
        .auto: Profile(
            codecCandidates: [],
            usesHEVCCodec: false,
            supportsVideoBitRate: false,
            isCompatible: { format in
                format.allowsFFmpegAutomaticVideoCodec || format.avFileType != nil
            }
        ),
        .h265CPU: Profile(
            codecCandidates: ["libx265"],
            usesHEVCCodec: true,
            supportsVideoBitRate: true,
            isCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                if muxers.contains("ipod") {
                    return false
                }
                return muxers.isEmpty ||
                    !muxers.isDisjoint(with: ["mp4", "mov", "matroska", "mpegts"])
            }
        ),
        .h265GPU: Profile(
            codecCandidates: ["hevc_videotoolbox"],
            usesHEVCCodec: true,
            supportsVideoBitRate: true,
            isCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                if muxers.contains("ipod") {
                    return false
                }
                return muxers.isEmpty ||
                    !muxers.isDisjoint(with: ["mp4", "mov", "matroska", "mpegts"])
            }
        ),
        .h264CPU: Profile(
            codecCandidates: ["libx264"],
            usesHEVCCodec: false,
            supportsVideoBitRate: true,
            isCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    !muxers.isDisjoint(with: ["mp4", "mov", "matroska", "ipod", "flv", "3gp", "avi", "mpegts", "mpeg"])
            }
        ),
        .h264GPU: Profile(
            codecCandidates: ["h264_videotoolbox"],
            usesHEVCCodec: false,
            supportsVideoBitRate: true,
            isCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    !muxers.isDisjoint(with: ["mp4", "mov", "matroska", "ipod", "flv", "3gp", "avi", "mpegts", "mpeg"])
            }
        ),
        .av1CPU: Profile(
            codecCandidates: ["libsvtav1", "libaom-av1", "librav1e"],
            usesHEVCCodec: false,
            supportsVideoBitRate: true,
            isCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                if muxers.contains("ipod") {
                    return false
                }
                return muxers.isEmpty ||
                    muxers.contains("webm") ||
                    muxers.contains("matroska") ||
                    muxers.contains("mp4")
            }
        ),
        .vp9CPU: Profile(
            codecCandidates: ["libvpx-vp9", "vp9"],
            usesHEVCCodec: false,
            supportsVideoBitRate: true,
            isCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("webm") ||
                    muxers.contains("matroska")
            }
        ),
        .vp8CPU: Profile(
            codecCandidates: ["libvpx", "vp8"],
            usesHEVCCodec: false,
            supportsVideoBitRate: true,
            isCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("webm") ||
                    muxers.contains("matroska") ||
                    muxers.contains("ogg")
            }
        ),
        .mpeg4CPU: Profile(
            codecCandidates: ["mpeg4"],
            usesHEVCCodec: false,
            supportsVideoBitRate: true,
            isCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    !muxers.isDisjoint(with: ["mp4", "mov", "matroska", "ipod", "3gp", "avi", "mpegts"])
            }
        ),
        .mpeg2CPU: Profile(
            codecCandidates: ["mpeg2video"],
            usesHEVCCodec: false,
            supportsVideoBitRate: true,
            isCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("mpegts") ||
                    muxers.contains("mpeg")
            }
        ),
        .proresGPU: Profile(
            codecCandidates: ["prores_videotoolbox"],
            usesHEVCCodec: false,
            supportsVideoBitRate: false,
            isCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("mov") ||
                    muxers.contains("matroska")
            }
        ),
        .proresCPU: Profile(
            codecCandidates: ["prores_ks", "prores_aw", "prores"],
            usesHEVCCodec: false,
            supportsVideoBitRate: false,
            isCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("mov") ||
                    muxers.contains("matroska")
            }
        )
    ]
}

extension VideoEncoderOption {
    nonisolated var profile: VideoEncoderOptionProfileCatalog.Profile {
        VideoEncoderOptionProfileCatalog.profiles[self] ?? VideoEncoderOptionProfileCatalog.profiles[.auto]!
    }
}
