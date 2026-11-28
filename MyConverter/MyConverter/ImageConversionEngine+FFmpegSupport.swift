import Foundation

extension ImageConversionEngine {
    nonisolated static func withStagedFFmpegInput<T>(
        _ inputURL: URL,
        operation: (URL) async throws -> T
    ) async throws -> T {
        try await FFmpegStagingSupport.withStagedInput(
            for: inputURL,
            makeError: { code, message in
                ImageConversionError.ffmpegFailed(code, message)
            },
            operation: operation
        )
    }

    nonisolated static func appendFFmpegFormatArguments(
        _ args: inout [String],
        outputSettings: ImageOutputSettings,
        selectedCodec: String? = nil,
        shouldPreserveAnimation: Bool = false
    ) {
        let formatID = outputSettings.containerFormat.normalizedID
        let qualityPercent = Int(((outputSettings.compressionQuality ?? 1.0) * 100).rounded())

        if formatID == "public.png" {
            if let compressionLevel = outputSettings.pngCompressionLevel {
                args.append(contentsOf: ["-compression_level", "\(max(0, min(compressionLevel, 9)))"])
            }
            return
        }

        if formatID == "org.webmproject.webp" {
            if outputSettings.compressionQuality != nil {
                args.append(contentsOf: ["-quality", "\(ImageQualityOption.ffmpegWebPQuality(fromPercent: qualityPercent))"])
            }
            if shouldPreserveAnimation {
                args.append(contentsOf: ["-loop", "0"])
            }
            return
        }

        if ["public.jpeg", "public.jpeg-2000"].contains(formatID) {
            if outputSettings.compressionQuality != nil {
                args.append(contentsOf: ["-q:v", "\(ImageQualityOption.ffmpegQScale(fromPercent: qualityPercent))"])
            }
            return
        }

        if ["public.heic", "public.avif"].contains(formatID) {
            if outputSettings.compressionQuality != nil {
                if selectedCodec == "hevc_videotoolbox" {
                    args.append(contentsOf: ["-q:v", "\(max(1, min(qualityPercent, 100)))"])
                } else if selectedCodec == "librav1e" {
                    args.append(contentsOf: ["-qp", "\(ImageQualityOption.ffmpegRav1eQP(fromPercent: qualityPercent))"])
                } else {
                    args.append(contentsOf: ["-crf", "\(ImageQualityOption.ffmpegCRF(fromPercent: qualityPercent))"])
                    if selectedCodec == "libaom-av1" {
                        args.append(contentsOf: ["-b:v", "0", "-cpu-used", "4"])
                        if !shouldPreserveAnimation {
                            args.append(contentsOf: ["-still-picture", "1"])
                        }
                    }
                }
            } else if selectedCodec == "libaom-av1" {
                args.append(contentsOf: ["-cpu-used", "4"])
                if !shouldPreserveAnimation {
                    args.append(contentsOf: ["-still-picture", "1"])
                }
            }
            args.append(contentsOf: ["-pix_fmt", "yuv420p"])
            if formatID == "public.heic" {
                args.append(contentsOf: ["-tag:v", "hvc1"])
            }
            return
        }

        if formatID == "com.compuserve.gif", shouldPreserveAnimation {
            args.append(contentsOf: ["-loop", "0"])
        }
    }

    nonisolated static func reportProgress(_ progress: Double, onProgress: @escaping ProgressHandler) async {
        let clamped = min(max(progress, 0), 1)
        await onProgress(clamped)
    }
}
