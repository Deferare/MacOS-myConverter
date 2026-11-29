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
                let clamped = max(0, min(compressionLevel, 9))
                let predictor = ImageConversionCoreSupport.ffmpegPNGPredictor(forLevel: clamped)
                args.append(contentsOf: [
                    "-compression_level", "\(clamped)",
                    "-pred", predictor
                ])
            }
            return
        }

        if formatID == "org.webmproject.webp" {
            args.append(contentsOf: ["-compression_level", "6"])
            if outputSettings.compressionQuality != nil {
                if qualityPercent >= 100 {
                    args.append(contentsOf: ["-lossless", "1"])
                }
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
                if formatID == "public.jpeg" && qualityPercent >= 90 {
                    args.append(contentsOf: ["-pix_fmt", "yuvj444p"])
                }
            }
            return
        }

        if ["public.heic", "public.avif"].contains(formatID) {
            if outputSettings.compressionQuality != nil {
                if selectedCodec == "hevc_videotoolbox" {
                    #if os(iOS)
                    let bitrateMbps = max(2, Int((Double(max(1, min(qualityPercent, 100))) * 0.25).rounded()))
                    args.append(contentsOf: ["-b:v", "\(bitrateMbps)M"])
                    #else
                    args.append(contentsOf: ["-q:v", "\(max(1, min(qualityPercent, 100)))"])
                    #endif
                } else if selectedCodec == "librav1e" {
                    args.append(contentsOf: ["-qp", "\(ImageQualityOption.ffmpegRav1eQP(fromPercent: qualityPercent))"])
                } else {
                    args.append(contentsOf: ["-crf", "\(ImageQualityOption.ffmpegCRF(fromPercent: qualityPercent))"])
                    if selectedCodec == "libaom-av1" {
                        args.append(contentsOf: ["-b:v", "0", "-cpu-used", "4"])
                        if !shouldPreserveAnimation {
                            args.append(contentsOf: ["-still-picture", "1"])
                        }
                    } else if selectedCodec == "libsvtav1" {
                        args.append(contentsOf: ["-preset", "6", "-svtav1-params", "tune=0"])
                    }
                }
            } else if selectedCodec == "libaom-av1" {
                args.append(contentsOf: ["-cpu-used", "4"])
                if !shouldPreserveAnimation {
                    args.append(contentsOf: ["-still-picture", "1"])
                }
            } else if selectedCodec == "libsvtav1" {
                args.append(contentsOf: ["-preset", "6", "-svtav1-params", "tune=0"])
            }
            let pixelFormat = ImageConversionCoreSupport.preferredFFmpegHEICOrAVIFPixelFormat(
                selectedCodec: selectedCodec,
                qualityPercent: qualityPercent,
                sourceHasAlpha: outputSettings.sourceHasAlpha
            )
            args.append(contentsOf: [
                "-pix_fmt", pixelFormat,
                "-color_range", "pc",
                "-colorspace", "bt709",
                "-color_primaries", "bt709",
                "-color_trc", "iec61966-2-1"
            ])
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

// MARK: - FFmpegOutputIntrospection

extension ImageConversionEngine {
    nonisolated static func inspectFFmpeg(using runtime: any FFmpegRuntime) throws -> FFmpegIntrospection {
        let cacheKey = runtime.cacheIdentity
        return try InFlightOperationSupport.loadCachedGroupedValue(
            cacheKey: cacheKey,
            on: introspectionCacheQueue,
            cachedValue: { introspectionCache[cacheKey] },
            existingInFlight: { introspectionInFlight[cacheKey] },
            storeInFlight: { introspectionInFlight[cacheKey] = $0 },
            missingResultError: ImageConversionError.ffmpegFailed(
                -1,
                "FFmpeg introspection did not produce a result."
            ),
            build: {
                try FFmpegParsingSupport.loadOrBuildIntrospection(
                    scope: "image",
                    runtime: runtime
                ) {
                    try buildFFmpegIntrospection(using: runtime)
                }
            },
            storeCachedValue: { introspectionCache[cacheKey] = $0 }
        )
    }

    nonisolated private static func buildFFmpegIntrospection(using runtime: any FFmpegRuntime) throws -> FFmpegIntrospection {
        let encodersOutput = try FFmpegParsingSupport.runCommandOutput(
            runtime: runtime,
            arguments: ["-hide_banner", "-encoders"],
            makeError: ImageConversionError.ffmpegFailed
        )
        let muxersOutput = try FFmpegParsingSupport.runCommandOutput(
            runtime: runtime,
            arguments: ["-hide_banner", "-muxers"],
            makeError: ImageConversionError.ffmpegFailed
        )

        let encoders = FFmpegParsingSupport.parseEncoders(from: encodersOutput, mediaFlag: "V")
        let muxerDescriptors = FFmpegParsingSupport.parseMuxerDescriptors(
            from: muxersOutput,
            lowercaseDescription: false
        )
        let muxerExtensions = FFmpegParsingSupport.collectMuxerExtensions(
            runtime: runtime,
            muxerDescriptors: muxerDescriptors,
            maxTokenLength: 16,
            shouldInclude: isLikelyImageMuxer(_:),
            fallbackExtension: { descriptor in
                ImageFormatOption.isLikelyImageFileExtension(descriptor.name) ? descriptor.name : nil
            }
        )

        return FFmpegIntrospection(
            videoEncoders: encoders,
            audioEncoders: [],
            muxers: Set(muxerDescriptors.map(\.name)),
            muxerExtensions: muxerExtensions
        )
    }

    nonisolated private static func isLikelyImageMuxer(_ descriptor: FFmpegMuxerDescriptor) -> Bool {
        let name = descriptor.name.lowercased()
        let description = descriptor.description.lowercased()

        let excludedStreamMuxers: Set<String> = [
            "image2pipe",
            "mjpeg",
            "mpjpeg",
            "smjpeg",
            "rawvideo",
            "yuv4mpegpipe",
            "singlejpeg"
        ]
        if excludedStreamMuxers.contains(name) {
            return false
        }

        let explicitNames: Set<String> = [
            "image2",
            "gif",
            "webp",
            "avif",
            "heif",
            "apng",
            "ico",
            "jpegxl",
            "jxl"
        ]
        if explicitNames.contains(name) {
            return true
        }

        if description.contains("pipe") || description.contains("multipart") || description.contains("raw ") {
            return false
        }

        let keywords = [
            "image",
            "animation",
            "gif",
            "webp",
            "avif",
            "heif",
            "heic",
            "jpeg",
            "jpg",
            "png",
            "tiff",
            "bmp",
            "ico",
            "jxl",
            "jpegxl"
        ]

        return keywords.contains(where: { description.contains($0) })
    }
}

// MARK: - FFmpegDecode

extension ImageConversionEngine {
    nonisolated static func ffmpegCanDecodeSource(
        runtime: any FFmpegRuntime,
        inputURL: URL
    ) -> Bool {
        (try? FFmpegStagingSupport.withStagedInputSync(
            for: inputURL,
            makeError: { code, message in
                ImageConversionError.ffmpegFailed(code, message)
            },
            operation: { stagedInputURL in
                let result = runtime.runCommandSync(
                    arguments: [
                        "-hide_banner",
                        "-loglevel", "error",
                        "-i", stagedInputURL.path,
                        "-map", "0:v:0",
                        "-frames:v", "1",
                        "-f", "null",
                        "-"
                    ]
                )
                return result.terminationStatus == 0
            }
        )) ?? false
    }
}
