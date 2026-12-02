import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ImageFormatProfile {
    let id: String
    let displayName: String
    let fileExtension: String
    let imageIOUTTypeIdentifier: String?
    let supportsCompressionQuality: Bool
    let supportsAnimation: Bool
    let supportsPNGCompressionLevel: Bool
    let ffmpegEncoderCandidates: [String]
    let ffmpegRequiredMuxers: [String]
    let preferredFFmpegMuxer: String?
    let allowsFFmpegAutomaticCodec: Bool

    nonisolated var asOption: ImageFormatOption {
        ImageFormatOption(
            id: id,
            displayName: displayName,
            fileExtension: fileExtension,
            imageIOUTTypeIdentifier: imageIOUTTypeIdentifier,
            supportsCompressionQuality: supportsCompressionQuality,
            supportsAnimation: supportsAnimation,
            supportsPNGCompressionLevel: supportsPNGCompressionLevel,
            ffmpegEncoderCandidates: ffmpegEncoderCandidates,
            ffmpegRequiredMuxers: ffmpegRequiredMuxers,
            preferredFFmpegMuxer: preferredFFmpegMuxer,
            allowsFFmpegAutomaticCodec: allowsFFmpegAutomaticCodec
        )
    }
}

enum ImageFormatCatalog {
}

// MARK: - ProfileGroups

extension ImageFormatCatalog {
    nonisolated static let ffmpegOnlyProfiles: [ImageFormatProfile] = {
        [
            byIdentifier["org.webmproject.webp"],
            byIdentifier["public.avif"],
            byIdentifier["public.heic"]
        ].compactMap(\.self)
    }()
}

// MARK: - FileExtensions

extension ImageFormatCatalog {
    nonisolated static let byFileExtension: [String: ImageFormatProfile] = {
        var map: [String: ImageFormatProfile] = [:]

        for profile in byIdentifier.values {
            let key = profile.fileExtension.lowercased()
            if map[key] == nil {
                map[key] = profile
            }

            if let identifier = profile.imageIOUTTypeIdentifier,
               let utType = FormatOptionUtilities.cachedUTType(forIdentifier: identifier),
               let preferred = utType.preferredFilenameExtension?.lowercased(),
               map[preferred] == nil {
                map[preferred] = profile
            }
        }

        map["jpeg"] = map["jpeg"] ?? map["jpg"]
        map["tif"] = map["tif"] ?? map["tiff"]
        map["heif"] = map["heif"] ?? map["heic"]
        map["j2k"] = map["j2k"] ?? map["jp2"]

        return map
    }()
}

// MARK: - Definitions

extension ImageFormatCatalog {
    nonisolated static let byIdentifier: [String: ImageFormatProfile] = {
        var map: [String: ImageFormatProfile] = [:]

        func add(
            identifier: String,
            displayName: String,
            fileExtension: String,
            supportsCompressionQuality: Bool,
            supportsAnimation: Bool,
            supportsPNGCompressionLevel: Bool,
            ffmpegEncoderCandidates: [String],
            ffmpegRequiredMuxers: [String] = [],
            preferredFFmpegMuxer: String? = nil,
            allowsFFmpegAutomaticCodec: Bool = false
        ) {
            map[identifier.lowercased()] = ImageFormatProfile(
                id: identifier.lowercased(),
                displayName: displayName,
                fileExtension: fileExtension,
                imageIOUTTypeIdentifier: identifier,
                supportsCompressionQuality: supportsCompressionQuality,
                supportsAnimation: supportsAnimation,
                supportsPNGCompressionLevel: supportsPNGCompressionLevel,
                ffmpegEncoderCandidates: ffmpegEncoderCandidates,
                ffmpegRequiredMuxers: ffmpegRequiredMuxers,
                preferredFFmpegMuxer: preferredFFmpegMuxer,
                allowsFFmpegAutomaticCodec: allowsFFmpegAutomaticCodec
            )
        }

        add(
            identifier: "public.png",
            displayName: "PNG",
            fileExtension: "png",
            supportsCompressionQuality: false,
            supportsAnimation: false,
            supportsPNGCompressionLevel: true,
            ffmpegEncoderCandidates: ["png"],
            ffmpegRequiredMuxers: ["image2"],
            preferredFFmpegMuxer: "image2"
        )
        add(
            identifier: "public.jpeg",
            displayName: "JPEG",
            fileExtension: "jpg",
            supportsCompressionQuality: true,
            supportsAnimation: false,
            supportsPNGCompressionLevel: false,
            ffmpegEncoderCandidates: ["mjpeg"],
            ffmpegRequiredMuxers: ["image2"],
            preferredFFmpegMuxer: "image2"
        )
        add(
            identifier: "public.heic",
            displayName: "HEIC",
            fileExtension: "heic",
            supportsCompressionQuality: true,
            supportsAnimation: false,
            supportsPNGCompressionLevel: false,
            ffmpegEncoderCandidates: ["hevc_videotoolbox", "libx265"],
            ffmpegRequiredMuxers: ["heif", "heic"],
            preferredFFmpegMuxer: "heif"
        )
        add(
            identifier: "com.compuserve.gif",
            displayName: "GIF",
            fileExtension: "gif",
            supportsCompressionQuality: false,
            supportsAnimation: true,
            supportsPNGCompressionLevel: false,
            ffmpegEncoderCandidates: ["gif"],
            ffmpegRequiredMuxers: ["gif"],
            preferredFFmpegMuxer: "gif"
        )
        add(
            identifier: "public.jpeg-2000",
            displayName: "JPEG 2000",
            fileExtension: "jp2",
            supportsCompressionQuality: true,
            supportsAnimation: false,
            supportsPNGCompressionLevel: false,
            ffmpegEncoderCandidates: ["libopenjpeg", "jpeg2000"],
            ffmpegRequiredMuxers: ["image2"],
            preferredFFmpegMuxer: "image2"
        )
        add(
            identifier: "org.webmproject.webp",
            displayName: "WebP",
            fileExtension: "webp",
            supportsCompressionQuality: true,
            supportsAnimation: true,
            supportsPNGCompressionLevel: false,
            ffmpegEncoderCandidates: ["libwebp", "libwebp_anim"],
            ffmpegRequiredMuxers: ["webp"],
            preferredFFmpegMuxer: "webp"
        )
        add(
            identifier: "public.avif",
            displayName: "AVIF",
            fileExtension: "avif",
            supportsCompressionQuality: true,
            supportsAnimation: false,
            supportsPNGCompressionLevel: false,
            ffmpegEncoderCandidates: ["libaom-av1", "libsvtav1", "librav1e"],
            ffmpegRequiredMuxers: ["avif"],
            preferredFFmpegMuxer: "avif"
        )
        add(
            identifier: "public.tiff",
            displayName: "TIFF",
            fileExtension: "tiff",
            supportsCompressionQuality: false,
            supportsAnimation: false,
            supportsPNGCompressionLevel: false,
            ffmpegEncoderCandidates: ["tiff"],
            ffmpegRequiredMuxers: ["image2"],
            preferredFFmpegMuxer: "image2"
        )
        add(
            identifier: "com.microsoft.bmp",
            displayName: "BMP",
            fileExtension: "bmp",
            supportsCompressionQuality: false,
            supportsAnimation: false,
            supportsPNGCompressionLevel: false,
            ffmpegEncoderCandidates: ["bmp"],
            ffmpegRequiredMuxers: ["image2"],
            preferredFFmpegMuxer: "image2"
        )
        add(
            identifier: "public.jpeg-xl",
            displayName: "JPEG XL",
            fileExtension: "jxl",
            supportsCompressionQuality: true,
            supportsAnimation: false,
            supportsPNGCompressionLevel: false,
            ffmpegEncoderCandidates: ["libjxl"],
            ffmpegRequiredMuxers: ["image2"],
            preferredFFmpegMuxer: "image2"
        )
        add(
            identifier: "public.apng",
            displayName: "APNG",
            fileExtension: "apng",
            supportsCompressionQuality: false,
            supportsAnimation: true,
            supportsPNGCompressionLevel: false,
            ffmpegEncoderCandidates: ["apng"],
            ffmpegRequiredMuxers: ["apng"],
            preferredFFmpegMuxer: "apng"
        )

        return map
    }()
}
