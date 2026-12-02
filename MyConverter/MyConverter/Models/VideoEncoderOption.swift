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

    nonisolated static func profile(for option: VideoEncoderOption) -> Profile {
        switch option {
        case .auto: autoProfile
        case .h265CPU: h265CPUProfile
        case .h265GPU: h265GPUProfile
        case .h264CPU: h264CPUProfile
        case .h264GPU: h264GPUProfile
        case .av1CPU: av1CPUProfile
        case .vp9CPU: vp9CPUProfile
        case .vp8CPU: vp8CPUProfile
        case .mpeg4CPU: mpeg4CPUProfile
        case .mpeg2CPU: mpeg2CPUProfile
        case .proresGPU: proresGPUProfile
        case .proresCPU: proresCPUProfile
        }
    }

    nonisolated private static let autoProfile = Profile(
        codecCandidates: [],
        usesHEVCCodec: false,
        supportsVideoBitRate: false,
        isCompatible: { format in
            format.allowsFFmpegAutomaticVideoCodec || format.avFileType != nil
        }
    )

    nonisolated private static let h265CPUProfile = Profile(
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
    )

    nonisolated private static let h265GPUProfile = Profile(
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
    )

    nonisolated private static let h264CPUProfile = Profile(
        codecCandidates: ["libx264"],
        usesHEVCCodec: false,
        supportsVideoBitRate: true,
        isCompatible: { format in
            let muxers = Set(format.ffmpegRequiredMuxers)
            return muxers.isEmpty ||
                !muxers.isDisjoint(with: ["mp4", "mov", "matroska", "ipod", "flv", "3gp", "avi", "mpegts", "mpeg"])
        }
    )

    nonisolated private static let h264GPUProfile = Profile(
        codecCandidates: ["h264_videotoolbox"],
        usesHEVCCodec: false,
        supportsVideoBitRate: true,
        isCompatible: { format in
            let muxers = Set(format.ffmpegRequiredMuxers)
            return muxers.isEmpty ||
                !muxers.isDisjoint(with: ["mp4", "mov", "matroska", "ipod", "flv", "3gp", "avi", "mpegts", "mpeg"])
        }
    )

    nonisolated private static let av1CPUProfile = Profile(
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
    )

    nonisolated private static let vp9CPUProfile = Profile(
        codecCandidates: ["libvpx-vp9", "vp9"],
        usesHEVCCodec: false,
        supportsVideoBitRate: true,
        isCompatible: { format in
            let muxers = Set(format.ffmpegRequiredMuxers)
            return muxers.isEmpty ||
                muxers.contains("webm") ||
                muxers.contains("matroska")
        }
    )

    nonisolated private static let vp8CPUProfile = Profile(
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
    )

    nonisolated private static let mpeg4CPUProfile = Profile(
        codecCandidates: ["mpeg4"],
        usesHEVCCodec: false,
        supportsVideoBitRate: true,
        isCompatible: { format in
            let muxers = Set(format.ffmpegRequiredMuxers)
            return muxers.isEmpty ||
                !muxers.isDisjoint(with: ["mp4", "mov", "matroska", "ipod", "3gp", "avi", "mpegts"])
        }
    )

    nonisolated private static let mpeg2CPUProfile = Profile(
        codecCandidates: ["mpeg2video"],
        usesHEVCCodec: false,
        supportsVideoBitRate: true,
        isCompatible: { format in
            let muxers = Set(format.ffmpegRequiredMuxers)
            return muxers.isEmpty ||
                muxers.contains("mpegts") ||
                muxers.contains("mpeg")
        }
    )

    nonisolated private static let proresGPUProfile = Profile(
        codecCandidates: ["prores_videotoolbox"],
        usesHEVCCodec: false,
        supportsVideoBitRate: false,
        isCompatible: { format in
            let muxers = Set(format.ffmpegRequiredMuxers)
            return muxers.isEmpty ||
                muxers.contains("mov") ||
                muxers.contains("matroska")
        }
    )

    nonisolated private static let proresCPUProfile = Profile(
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
}

extension VideoEncoderOption {
    nonisolated var profile: VideoEncoderOptionProfileCatalog.Profile {
        VideoEncoderOptionProfileCatalog.profile(for: self)
    }
}
