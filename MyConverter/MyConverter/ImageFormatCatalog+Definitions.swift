import Foundation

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

        return map
    }()
}
