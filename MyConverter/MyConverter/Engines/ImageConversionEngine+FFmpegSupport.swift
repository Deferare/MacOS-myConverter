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
        shouldPreserveAnimation: Bool = false,
        targetDimensions: (width: Int, height: Int)? = nil
    ) {
        let formatID = outputSettings.containerFormat.normalizedID
        let rawQuality = outputSettings.compressionQuality ?? 1.0
        let safeQuality = rawQuality.isFinite ? min(max(rawQuality, 0), 1) : 1.0
        let qualityPercent = Int((safeQuality * 100).rounded())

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
            // Keep level 6 for maximum WebP compression efficiency (level 4 bloats output by ~20% at equal quality).
            args.append(contentsOf: ["-compression_level", "6"])
            if outputSettings.compressionQuality != nil {
                // Keep Best (100%) in high-fidelity lossy mode rather than forcing `-lossless 1`,
                // which inflates lossy JPEG/GIF inputs by 5-8x.
                let webpQuality = qualityPercent >= 100
                    ? 96
                    : ImageQualityOption.ffmpegWebPQuality(fromPercent: qualityPercent)
                args.append(contentsOf: ["-quality", "\(webpQuality)"])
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
            if formatID == "public.jpeg" {
                let jpegPixFmt = (outputSettings.compressionQuality == nil || qualityPercent >= 90)
                    ? "yuvj444p"
                    : "yuvj420p"
                args.append(contentsOf: ["-pix_fmt", jpegPixFmt])
            }
            return
        }

        if ["public.heic", "public.heif", "public.avif"].contains(formatID) {
            let aomTileArgs: [String]
            if selectedCodec == "libaom-av1" {
                let dims = targetDimensions ?? outputSettings.resolution ?? (width: 1920, height: 1080)
                aomTileArgs = FFmpegVideoEncodingSupport.aomAV1TileArguments(
                    width: dims.width,
                    height: dims.height
                )
            } else {
                aomTileArgs = []
            }
            if outputSettings.compressionQuality != nil {
                if selectedCodec == "hevc_videotoolbox" {
                    #if os(iOS)
                    let bitrateMbps = max(2, Int((Double(max(1, min(qualityPercent, 100))) * 0.25).rounded()))
                    args.append(contentsOf: ["-b:v", "\(bitrateMbps)M"])
                    #else
                    // Map 1..100% into VideoToolbox's practical 38..82 range for high fidelity without -q:v 100 bloat.
                    let clampedPercent = Double(max(1, min(qualityPercent, 100)))
                    let vtQuality = Int((38.0 + (clampedPercent / 100.0) * 44.0).rounded())
                    args.append(contentsOf: ["-allow_sw", "1", "-power_efficient", "0", "-q:v", "\(vtQuality)"])
                    #endif
                } else if selectedCodec == "librav1e" {
                    args.append(contentsOf: ["-qp", "\(ImageQualityOption.ffmpegRav1eQP(fromPercent: qualityPercent))"])
                } else {
                    args.append(contentsOf: ["-crf", "\(ImageQualityOption.ffmpegCRF(fromPercent: qualityPercent))"])
                    if selectedCodec == "libaom-av1" {
                        args.append(contentsOf: ["-b:v", "0", "-cpu-used", "4", "-row-mt", "1"] + aomTileArgs)
                        if !shouldPreserveAnimation {
                            args.append(contentsOf: ["-still-picture", "1"])
                        }
                    } else if selectedCodec == "libsvtav1" {
                        args.append(contentsOf: ["-preset", "6", "-svtav1-params", FFmpegExecutionBudget.svtAV1Params()])
                    }
                }
            } else if selectedCodec == "hevc_videotoolbox" {
                #if os(iOS)
                args.append(contentsOf: ["-b:v", "25M"])
                #else
                args.append(contentsOf: ["-allow_sw", "1", "-power_efficient", "0", "-q:v", "82"])
                #endif
            } else if selectedCodec == "libaom-av1" {
                args.append(contentsOf: ["-cpu-used", "4", "-row-mt", "1"] + aomTileArgs)
                if !shouldPreserveAnimation {
                    args.append(contentsOf: ["-still-picture", "1"])
                }
            } else if selectedCodec == "libsvtav1" {
                args.append(contentsOf: ["-preset", "6", "-svtav1-params", FFmpegExecutionBudget.svtAV1Params()])
            }
            let pixelFormat = ImageConversionCoreSupport.preferredFFmpegHEICOrAVIFPixelFormat(
                selectedCodec: selectedCodec,
                qualityPercent: qualityPercent,
                sourceHasAlpha: outputSettings.sourceHasAlpha
            )
            // Preserve source color primaries/transfer (e.g. Display P3) instead of overriding to bt709.
            args.append(contentsOf: [
                "-pix_fmt", pixelFormat,
                "-color_range", "pc"
            ])
            if ["public.heic", "public.heif"].contains(formatID) {
                args.append(contentsOf: ["-tag:v", "hvc1"])
            }
            return
        }

        if formatID == "public.apng", shouldPreserveAnimation {
            args.append(contentsOf: ["-plays", "0"])
            return
        }

        if formatID == "com.compuserve.gif", shouldPreserveAnimation {
            args.append(contentsOf: ["-loop", "0"])
        }
    }

    nonisolated static func reportProgress(_ progress: Double, onProgress: @escaping ProgressHandler) async {
        let clamped = progress.isFinite ? min(max(progress, 0), 1) : 0
        await onProgress(clamped)
    }
}

// MARK: - FFmpegOutputIntrospection

extension ImageConversionEngine {
    nonisolated static func inspectFFmpeg(using runtime: any FFmpegRuntime) throws -> FFmpegIntrospection {
        let cacheKey = runtime.cacheIdentity
        return try InFlightOperationSupport.loadCachedGroupedValue(
            using: introspectionCache,
            cachedValue: { $0.cache[cacheKey] },
            existingInFlight: { $0.inFlight[cacheKey] },
            storeInFlight: { $0.inFlight[cacheKey] = $1 },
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
            storeCachedValue: { $0.cache[cacheKey] = $1 }
        )
    }

    nonisolated private static func buildFFmpegIntrospection(using runtime: any FFmpegRuntime) throws -> FFmpegIntrospection {
        let encodersOutput: String
        let muxersOutput: String
        #if os(macOS)
        let group = DispatchGroup()
        nonisolated(unsafe) var encodersResult: Result<String, Error> = .failure(ImageConversionError.ffmpegFailed(-1, "Missing encoders output"))
        nonisolated(unsafe) var muxersResult: Result<String, Error> = .failure(ImageConversionError.ffmpegFailed(-1, "Missing muxers output"))
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            encodersResult = Result {
                try FFmpegParsingSupport.runCommandOutput(
                    runtime: runtime,
                    arguments: ["-hide_banner", "-encoders"],
                    makeError: ImageConversionError.ffmpegFailed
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
                    makeError: ImageConversionError.ffmpegFailed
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
            makeError: ImageConversionError.ffmpegFailed
        )
        muxersOutput = try FFmpegParsingSupport.runCommandOutput(
            runtime: runtime,
            arguments: ["-hide_banner", "-muxers"],
            makeError: ImageConversionError.ffmpegFailed
        )
        #endif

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
            "jpeg_mpf",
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
    nonisolated static func ffmpegProbeDecodedImage(
        runtime: any FFmpegRuntime,
        inputURL: URL
    ) async -> (canDecode: Bool, hasAlpha: Bool) {
        guard !Task.isCancelled else { return (false, false) }
        return (try? await FFmpegStagingSupport.withStagedInput(
            for: inputURL,
            makeError: { code, message in
                ImageConversionError.ffmpegFailed(code, message)
            },
            operation: { stagedInputURL in
                let result = try await runtime.runCommand(
                    arguments: [
                        "-hide_banner",
                        "-loglevel", "info",
                        "-i", stagedInputURL.path(percentEncoded: false),
                        "-map", "0:v:0",
                        "-frames:v", "1",
                        "-f", "null",
                        "-"
                    ],
                    outputLineHandler: nil
                )
                guard result.terminationStatus == 0 else {
                    return (false, false)
                }
                let metadata = FFmpegVideoEncodingSupport.parseSourceStreamMetadata(from: result.output)
                return (true, metadata.hasAlpha)
            }
        )) ?? (false, false)
    }

    nonisolated static func ffmpegCanDecodeSource(
        runtime: any FFmpegRuntime,
        inputURL: URL
    ) async -> Bool {
        await ffmpegProbeDecodedImage(runtime: runtime, inputURL: inputURL).canDecode
    }
}
