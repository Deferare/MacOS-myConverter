import AppIntents
import AVFoundation
import Foundation
import UniformTypeIdentifiers

// MARK: - Format Choices

nonisolated enum VideoOutputFormatChoice: String, AppEnum, Sendable {
    case mp4
    case mov
    case mkv
    case webm
    case gif

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Video Format"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .mp4: "MP4",
        .mov: "MOV",
        .mkv: "MKV",
        .webm: "WebM",
        .gif: "GIF"
    ]

    var videoFormatOption: VideoFormatOption {
        let identifier: String = switch self {
        case .mp4: AVFileType.mp4.rawValue.lowercased()
        case .mov: AVFileType.mov.rawValue.lowercased()
        case .mkv: "ffmpeg.mkv"
        case .webm: "ffmpeg.webm"
        case .gif: "ffmpeg.gif"
        }
        return VideoFormatCatalog.byIdentifier[identifier]?.asOption
            ?? VideoFormatOption.fromFFmpegExtension("mp4", muxer: "mp4")
    }

    var contentType: UTType {
        switch self {
        case .mp4: .mpeg4Movie
        case .mov: .quickTimeMovie
        case .gif: .gif
        case .mkv, .webm:
            FormatOptionUtilities.cachedUTType(forFilenameExtension: rawValue) ?? .movie
        }
    }
}

nonisolated enum ImageOutputFormatChoice: String, AppEnum, Sendable {
    case png
    case jpeg
    case webp
    case heic
    case avif
    case gif

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Image Format"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .png: "PNG",
        .jpeg: "JPEG",
        .webp: "WebP",
        .heic: "HEIC",
        .avif: "AVIF",
        .gif: "GIF"
    ]

    var imageFormatOption: ImageFormatOption {
        let identifier: String = switch self {
        case .png: "public.png"
        case .jpeg: "public.jpeg"
        case .webp: "org.webmproject.webp"
        case .heic: "public.heic"
        case .avif: "public.avif"
        case .gif: "com.compuserve.gif"
        }
        return ImageFormatCatalog.byIdentifier[identifier]?.asOption
            ?? ImageFormatOption.fromImageIOTypeIdentifier("public.png")
    }

    var contentType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .webp: .webP
        case .heic: .heic
        case .gif: .gif
        case .avif:
            FormatOptionUtilities.cachedUTType(forFilenameExtension: "avif") ?? .image
        }
    }
}

nonisolated enum AudioOutputFormatChoice: String, AppEnum, Sendable {
    case m4a
    case mp3
    case wav
    case flac
    case opus

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Audio Format"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .m4a: "M4A",
        .mp3: "MP3",
        .wav: "WAV",
        .flac: "FLAC",
        .opus: "Opus"
    ]

    var audioFormatOption: AudioFormatOption {
        let identifier = "ffmpeg.\(rawValue)"
        return AudioFormatCatalog.byIdentifier[identifier]?.asOption
            ?? AudioFormatOption.fromFFmpegExtension("m4a", muxer: "ipod")
    }

    var contentType: UTType {
        switch self {
        case .m4a: .mpeg4Audio
        case .mp3: .mp3
        case .wav: .wav
        case .flac, .opus:
            FormatOptionUtilities.cachedUTType(forFilenameExtension: rawValue) ?? .audio
        }
    }
}

// MARK: - Advanced Option Choices

nonisolated enum MediaResolutionChoice: String, AppEnum, Sendable {
    case original
    case uhd4K
    case qhd1440p
    case fhd1080p
    case hd720p
    case sd480p

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Resolution"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .original: "Original",
        .uhd4K: "4K (3840x2160)",
        .qhd1440p: "1440p (2560x1440)",
        .fhd1080p: "1080p (1920x1080)",
        .hd720p: "720p (1280x720)",
        .sd480p: "480p (640x480)"
    ]

    var dimensions: (width: Int, height: Int)? {
        switch self {
        case .original: nil
        case .uhd4K: (3840, 2160)
        case .qhd1440p: (2560, 1440)
        case .fhd1080p: (1920, 1080)
        case .hd720p: (1280, 720)
        case .sd480p: (640, 480)
        }
    }
}

nonisolated enum VideoQualityChoice: String, AppEnum, Sendable {
    case best
    case high
    case balanced
    case compact

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Video Quality"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .best: "Best",
        .high: "High",
        .balanced: "Balanced",
        .compact: "Small File"
    ]

    var preset: VideoQualityPreset {
        switch self {
        case .best: .best
        case .high: .high
        case .balanced: .balanced
        case .compact: .compact
        }
    }
}

nonisolated enum VideoFrameRateChoice: String, AppEnum, Sendable {
    case original
    case fps60
    case fps30
    case fps24
    case fps15
    case fps10

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Frame Rate"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .original: "Original",
        .fps60: "60 FPS",
        .fps30: "30 FPS",
        .fps24: "24 FPS",
        .fps15: "15 FPS",
        .fps10: "10 FPS"
    ]

    var fps: Int? {
        switch self {
        case .original: nil
        case .fps60: 60
        case .fps30: 30
        case .fps24: 24
        case .fps15: 15
        case .fps10: 10
        }
    }
}

nonisolated enum GIFSpeedChoice: String, AppEnum, Sendable {
    case x0_5
    case x1_0
    case x1_25
    case x1_5
    case x2_0
    case x3_0

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "GIF Speed"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .x0_5: "0.5x",
        .x1_0: "1.0x",
        .x1_25: "1.25x",
        .x1_5: "1.5x",
        .x2_0: "2.0x",
        .x3_0: "3.0x"
    ]

    var multiplier: Double {
        switch self {
        case .x0_5: 0.5
        case .x1_0: 1.0
        case .x1_25: 1.25
        case .x1_5: 1.5
        case .x2_0: 2.0
        case .x3_0: 3.0
        }
    }
}

nonisolated enum ImageQualityChoice: String, AppEnum, Sendable {
    case best
    case high
    case medium
    case low

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Image Quality"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .best: "Best (100%)",
        .high: "High (90%)",
        .medium: "Medium (75%)",
        .low: "Low (60%)"
    ]

    var compressionQuality: Double {
        switch self {
        case .best: 1.0
        case .high: 0.90
        case .medium: 0.75
        case .low: 0.60
        }
    }
}

nonisolated enum AudioBitRateChoice: String, AppEnum, Sendable {
    case auto
    case kbps320
    case kbps256
    case kbps192
    case kbps128
    case kbps96
    case kbps64

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Audio Bit Rate"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .auto: "Auto",
        .kbps320: "320 Kbps",
        .kbps256: "256 Kbps",
        .kbps192: "192 Kbps",
        .kbps128: "128 Kbps",
        .kbps96: "96 Kbps",
        .kbps64: "64 Kbps"
    ]

    var kbps: Int? {
        switch self {
        case .auto: nil
        case .kbps320: 320
        case .kbps256: 256
        case .kbps192: 192
        case .kbps128: 128
        case .kbps96: 96
        case .kbps64: 64
        }
    }
}

nonisolated enum AudioChannelChoice: String, AppEnum, Sendable {
    case auto
    case stereo
    case mono

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Audio Channels"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .auto: "Auto",
        .stereo: "Stereo",
        .mono: "Mono"
    ]

    var channelCount: Int? {
        switch self {
        case .auto: nil
        case .stereo: 2
        case .mono: 1
        }
    }
}
