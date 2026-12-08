import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import UniformTypeIdentifiers
import VideoToolbox
import Vision

// MARK: - OS 26/27 Apple Silicon VideoToolbox (VTFrameProcessor), Vision & CoreImage Video Restoration Engine

nonisolated enum StudioVideoToolboxAppleEngines {
    struct VideoEnhanceOutput: Sendable {
        let output: StudioOutputFile
        let usedHardwareVTFrameProcessor: Bool
        let detailLabel: String
    }

    // MARK: - 1. Apple Silicon VideoToolbox Neural/GPU Super-Resolution (2× / 4× Video Upscaling)

    static func upscaleVideoSuperResolution(
        _ file: IntentFile,
        scaleFactor: Double = 2.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let requestedScale: Float = scaleFactor >= 3.0 ? 4.0 : 2.0
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let scaleTag = "\(Int(requestedScale))x"
        let destURL = outputDir.appending(
            path: "\(stem)_superres_\(scaleTag)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        #if canImport(VideoToolbox)
        if #available(macOS 26.0, iOS 26.0, *),
           VTLowLatencySuperResolutionScalerConfiguration.isSupported {
            if let hwResult = try? await runVTSuperResolution(
                sourceURL: src.url,
                destURL: destURL,
                requestedScale: requestedScale,
                onSubProgress: onSubProgress
            ) {
                return VideoEnhanceOutput(
                    output: makeOutputFile(url: destURL, filename: "\(stem)_upscaled_\(hwResult.scaleTag).mp4"),
                    usedHardwareVTFrameProcessor: true,
                    detailLabel: "VideoToolbox VTFrameProcessor \(hwResult.scaleTag) (\(hwResult.outWidth)×\(hwResult.outHeight))"
                )
            }
            try? OutputPathUtilities.removeFileIfExists(at: destURL)
        }
        #endif

        // Clean Metal CoreImage Lanczos + UnsharpMask fallback when dimensions exceed hardware VTFrameProcessor limits
        let fallbackDims = try await runCoreImageVideoUpscaleFallback(
            sourceURL: src.url,
            destURL: destURL,
            scaleFactor: CGFloat(requestedScale),
            onSubProgress: onSubProgress
        )
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_upscaled_\(scaleTag).mp4"),
            usedHardwareVTFrameProcessor: false,
            detailLabel: "CoreImage Metal \(scaleTag) (\(fallbackDims.width)×\(fallbackDims.height))"
        )
    }

    // MARK: - 2. Apple Silicon VideoToolbox Optical-Flow Frame Interpolation (60fps/120fps or Smooth Slow-Motion)

    static func interpolateVideoFrameRate(
        _ file: IntentFile,
        multiplier: Int = 2,
        slowMotion: Bool = false,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let clampedMult = multiplier >= 4 ? 4 : 2
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let modeTag = slowMotion ? "slowmo_\(clampedMult)x" : "interp_\(clampedMult)x"
        let destURL = outputDir.appending(
            path: "\(stem)_\(modeTag)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        #if canImport(VideoToolbox)
        if #available(macOS 26.0, iOS 26.0, *),
           VTLowLatencyFrameInterpolationConfiguration.isSupported {
            if let hwResult = try? await runVTFrameInterpolation(
                sourceURL: src.url,
                destURL: destURL,
                multiplier: clampedMult,
                slowMotion: slowMotion,
                onSubProgress: onSubProgress
            ) {
                let label = slowMotion
                    ? "VideoToolbox Optical-Flow \(clampedMult)× Smooth Slow-Motion (\(String(format: "%.0f", hwResult.outputFPS))fps)"
                    : "VideoToolbox Optical-Flow \(String(format: "%.0f", hwResult.sourceFPS))fps → \(String(format: "%.0f", hwResult.outputFPS))fps"
                return VideoEnhanceOutput(
                    output: makeOutputFile(url: destURL, filename: "\(stem)_\(modeTag).mp4"),
                    usedHardwareVTFrameProcessor: true,
                    detailLabel: label
                )
            }
            try? OutputPathUtilities.removeFileIfExists(at: destURL)
        }
        #endif

        // FFmpeg optical-flow minterpolate fallback
        let targetFPS = slowMotion ? 60.0 : (clampedMult >= 4 ? 120.0 : 60.0)
        let vf = slowMotion
            ? "minterpolate=fps=\(Int(targetFPS)):mi_mode=mci:mc_mode=aobmc:vsbmc=1,setpts=\(clampedMult)*PTS"
            : "minterpolate=fps=\(Int(targetFPS)):mi_mode=mci:mc_mode=aobmc:vsbmc=1"
        let req = StudioCustomFFmpegRequest(
            outputExtension: "mp4",
            videoFilter: vf,
            videoCodec: "hevc_videotoolbox",
            disableAudio: slowMotion
        )
        let outputs = try await StudioAdvancedEngines.runCustomFFmpegPipeline([file], request: req, onSubProgress: onSubProgress)
        guard let first = outputs.first else { throw StudioAdvancedEngineError.exportFailed }
        return VideoEnhanceOutput(
            output: first,
            usedHardwareVTFrameProcessor: false,
            detailLabel: slowMotion ? "FFmpeg Optical-Flow \(clampedMult)× Slow-Motion" : "FFmpeg \(Int(targetFPS))fps Interpolation"
        )
    }

    // MARK: - 3. Apple Silicon VideoToolbox Hardware Temporal Video Denoising

    static func denoiseVideoTemporally(
        _ file: IntentFile,
        strength: Double = 0.55,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let clampedStrength = max(0.1, min(strength, 1.0))
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_denoised_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        #if canImport(VideoToolbox)
        if #available(macOS 26.0, iOS 26.0, *),
           VTTemporalNoiseFilterConfiguration.isSupported {
            if (try? await runVTTemporalDenoise(
                sourceURL: src.url,
                destURL: destURL,
                strength: Float(clampedStrength),
                onSubProgress: onSubProgress
            )) != nil {
                return VideoEnhanceOutput(
                    output: makeOutputFile(url: destURL, filename: "\(stem)_denoised.mp4"),
                    usedHardwareVTFrameProcessor: true,
                    detailLabel: "VideoToolbox Temporal Noise Filter (\(Int((clampedStrength * 100).rounded()))%)"
                )
            }
            try? OutputPathUtilities.removeFileIfExists(at: destURL)
        }
        #endif

        // FFmpeg hqdn3d temporal+spatial denoise fallback
        let lumaSpatial = String(format: "%.1f", 2.0 + clampedStrength * 6.0)
        let lumaTemporal = String(format: "%.1f", 3.0 + clampedStrength * 9.0)
        let req = StudioCustomFFmpegRequest(
            outputExtension: "mp4",
            videoFilter: "hqdn3d=\(lumaSpatial):\(lumaSpatial):\(lumaTemporal):\(lumaTemporal)",
            videoCodec: "hevc_videotoolbox"
        )
        let outputs = try await StudioAdvancedEngines.runCustomFFmpegPipeline([file], request: req, onSubProgress: onSubProgress)
        guard let first = outputs.first else { throw StudioAdvancedEngineError.exportFailed }
        return VideoEnhanceOutput(
            output: first,
            usedHardwareVTFrameProcessor: false,
            detailLabel: "FFmpeg Temporal Denoise (\(Int((clampedStrength * 100).rounded()))%)"
        )
    }

    // MARK: - 4. Apple Silicon VideoToolbox Cinematic Optical-Flow Motion Blur

    static func applyVideoMotionBlur(
        _ file: IntentFile,
        strength: Int = 50,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let clampedStrength = max(1, min(strength, 100))
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_motionblur_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        #if canImport(VideoToolbox)
        if #available(macOS 26.0, iOS 26.0, *),
           VTMotionBlurConfiguration.isSupported {
            if (try? await runVTMotionBlur(
                sourceURL: src.url,
                destURL: destURL,
                strength: clampedStrength,
                onSubProgress: onSubProgress
            )) != nil {
                return VideoEnhanceOutput(
                    output: makeOutputFile(url: destURL, filename: "\(stem)_motionblur.mp4"),
                    usedHardwareVTFrameProcessor: true,
                    detailLabel: "VideoToolbox Optical-Flow Motion Blur (\(clampedStrength)/100)"
                )
            }
            try? OutputPathUtilities.removeFileIfExists(at: destURL)
        }
        #endif

        // FFmpeg temporal frame blend fallback
        let req = StudioCustomFFmpegRequest(
            outputExtension: "mp4",
            videoFilter: "tblend=all_mode=average",
            videoCodec: "hevc_videotoolbox"
        )
        let outputs = try await StudioAdvancedEngines.runCustomFFmpegPipeline([file], request: req, onSubProgress: onSubProgress)
        guard let first = outputs.first else { throw StudioAdvancedEngineError.exportFailed }
        return VideoEnhanceOutput(
            output: first,
            usedHardwareVTFrameProcessor: false,
            detailLabel: "FFmpeg Temporal Motion Blur (\(clampedStrength)/100)"
        )
    }

    // MARK: - 5. Apple Vision + CoreImage Metal Hardware Video Stabilization

    static func stabilizeVideoWithVision(
        _ file: IntentFile,
        smoothness: Double = 0.65,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let clampedSmooth = max(0.2, min(smoothness, 1.0))
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_stabilized_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let analyzedFrames = try await runVisionVideoStabilization(
            sourceURL: src.url,
            destURL: destURL,
            smoothness: clampedSmooth,
            onSubProgress: onSubProgress
        )
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_stabilized.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "Apple Vision + Metal Stabilization (\(analyzedFrames) frames)"
        )
    }

    // MARK: - 6. Hardware CoreImage + AVFoundation Automatic Video Color & Clarity Enhancement

    static func autoEnhanceVideoColorAndClarity(
        _ file: IntentFile,
        sharpen: Bool = true,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_enhanced_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard (try await asset.loadTracks(withMediaType: .video).first) != nil else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            // Sample representative frame to determine consistent global CoreImage auto-adjustment parameters
            // so video exposure/white-balance stays rock-steady without frame-to-frame flicker.
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 640)
            let dur = try await asset.load(.duration)
            let durSec = max(0.1, CMTimeGetSeconds(dur))
            let sampleTime = CMTime(seconds: min(durSec * 0.25, 4.0), preferredTimescale: 600)
            let sampleCI: CIImage? = (try? await generator.image(at: sampleTime).image).map { CIImage(cgImage: $0) }
            struct SampledCIFilterSpec: @unchecked Sendable {
                let name: String
                let params: [String: Any]
            }
            let sampledFilters: [SampledCIFilterSpec] = sampleCI.map { img in
                img.autoAdjustmentFilters(options: [.redEye: false]).compactMap { filter in
                    var copiedParams: [String: Any] = [:]
                    for key in filter.inputKeys where key != kCIInputImageKey {
                        if let val = filter.value(forKey: key) {
                            copiedParams[key] = val
                        }
                    }
                    return SampledCIFilterSpec(name: filter.name, params: copiedParams)
                }
            } ?? []
            onSubProgress?(0.2)

            let videoComp = try await AVMutableVideoComposition.videoComposition(
                with: asset,
                applyingCIFiltersWithHandler: { request in
                    var image = request.sourceImage.clampedToExtent()
                    let extent = request.sourceImage.extent
                    for spec in sampledFilters {
                        if let f = CIFilter(name: spec.name) {
                            f.setValue(image, forKey: kCIInputImageKey)
                            for (k, v) in spec.params {
                                f.setValue(v, forKey: k)
                            }
                            if let out = f.outputImage {
                                image = out
                            }
                        }
                    }
                    if sharpen, let sharp = CIFilter(name: "CIUnsharpMask") {
                        sharp.setValue(image, forKey: kCIInputImageKey)
                        sharp.setValue(1.8, forKey: kCIInputRadiusKey)
                        sharp.setValue(0.42, forKey: kCIInputIntensityKey)
                        if let out = sharp.outputImage {
                            image = out
                        }
                    }
                    request.finish(with: image.cropped(to: extent), context: nil)
                }
            )

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            onSubProgress?(1.0)
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_enhanced.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: sharpen ? "CoreImage Metal Auto-Enhance + Clarity" : "CoreImage Metal Auto-Enhance"
        )
    }

    // MARK: - Hardware VideoToolbox VTFrameProcessor Implementations

    #if canImport(VideoToolbox)
    @available(macOS 26.0, iOS 26.0, *)
    private static func runVTSuperResolution(
        sourceURL: URL,
        destURL: URL,
        requestedScale: Float,
        onSubProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (scaleTag: String, outWidth: Int, outHeight: Int) {
        try await SecurityScopedResourceAccess.withAccess(to: sourceURL) {
            let asset = AVURLAsset(url: sourceURL)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let duration = try await asset.load(.duration)
            let nominalFPS = max(1.0, Double(try await videoTrack.load(.nominalFrameRate)))
            let srcW = Int(abs(naturalSize.width).rounded())
            let srcH = Int(abs(naturalSize.height).rounded())
            guard srcW >= 64, srcH >= 64 else { throw StudioAdvancedEngineError.exportFailed }

            let supportedScales = VTLowLatencySuperResolutionScalerConfiguration.supportedScaleFactors(
                frameWidth: srcW,
                frameHeight: srcH
            )
            guard !supportedScales.isEmpty else {
                throw StudioAdvancedEngineError.exportFailed
            }
            let chosenScale = supportedScales.min(by: { abs($0 - requestedScale) < abs($1 - requestedScale) }) ?? supportedScales[0]
            let config = VTLowLatencySuperResolutionScalerConfiguration(
                frameWidth: srcW,
                frameHeight: srcH,
                scaleFactor: chosenScale
            )

            let outW = max(2, Int((Float(srcW) * chosenScale).rounded()) & ~1)
            let outH = max(2, Int((Float(srcH) * chosenScale).rounded()) & ~1)
            let srcAttrs = mergedIOSurfaceAttributes(config.sourcePixelBufferAttributes, width: srcW, height: srcH)
            let dstAttrs = mergedIOSurfaceAttributes(config.destinationPixelBufferAttributes, width: outW, height: outH)

            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: srcAttrs)
            videoOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(videoOutput) else { throw StudioAdvancedEngineError.exportFailed }
            reader.add(videoOutput)

            let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
            var audioOutput: AVAssetReaderTrackOutput?
            if let audioTrack {
                let ao = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                ao.alwaysCopiesSampleData = false
                if reader.canAdd(ao) {
                    reader.add(ao)
                    audioOutput = ao
                }
            }

            try? OutputPathUtilities.removeFileIfExists(at: destURL)
            let writer = try AVAssetWriter(outputURL: destURL, fileType: .mp4)
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: outW,
                AVVideoHeightKey: outH,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: estimatedTargetBitrate(width: outW, height: outH, fps: nominalFPS)
                ]
            ]
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.expectsMediaDataInRealTime = false
            videoInput.transform = preferredTransform
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: videoInput,
                sourcePixelBufferAttributes: dstAttrs
            )
            guard writer.canAdd(videoInput) else { throw StudioAdvancedEngineError.exportFailed }
            writer.add(videoInput)

            var audioInput: AVAssetWriterInput?
            if let audioTrack, audioOutput != nil {
                let formatHint = try await audioTrack.load(.formatDescriptions).first
                let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: formatHint)
                ai.expectsMediaDataInRealTime = false
                if writer.canAdd(ai) {
                    writer.add(ai)
                    audioInput = ai
                }
            }

            let processor = VTFrameProcessor()
            try processor.startSession(configuration: config)
            defer { processor.endSession() }

            guard reader.startReading(), writer.startWriting() else {
                throw StudioAdvancedEngineError.exportFailed
            }
            writer.startSession(atSourceTime: .zero)

            let totalSec = max(0.1, CMTimeGetSeconds(duration))
            let dstPool = try createPixelBufferPool(attributes: dstAttrs)

            while let sampleBuffer = videoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let srcPixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                let dstBuffer = try allocatePixelBuffer(from: dstPool)
                guard let srcFrame = VTFrameProcessorFrame(buffer: srcPixelBuffer, presentationTimeStamp: pts),
                      let dstFrame = VTFrameProcessorFrame(buffer: dstBuffer, presentationTimeStamp: pts) else {
                    continue
                }
                let params = VTLowLatencySuperResolutionScalerParameters(
                    sourceFrame: srcFrame,
                    destinationFrame: dstFrame
                )
                try await processFrame(processor: processor, parameters: params)
                try await waitUntilReady(videoInput)
                adaptor.append(dstBuffer, withPresentationTime: pts)
                let progress = min(0.95, max(0, CMTimeGetSeconds(pts) / totalSec))
                onSubProgress?(progress)
            }
            videoInput.markAsFinished()

            if let ao = audioOutput, let ai = audioInput {
                while let audioSample = ao.copyNextSampleBuffer() {
                    try Task.checkCancellation()
                    try await waitUntilReady(ai)
                    ai.append(audioSample)
                }
                ai.markAsFinished()
            }

            await writer.finishWriting()
            guard writer.status == .completed else {
                throw StudioAdvancedEngineError.exportFailed
            }
            onSubProgress?(1.0)
            let scaleTag = chosenScale.truncatingRemainder(dividingBy: 1) == 0
                ? "\(Int(chosenScale))x"
                : String(format: "%.1fx", chosenScale)
            return (scaleTag, outW, outH)
        }
    }

    @available(macOS 26.0, iOS 26.0, *)
    private static func runVTFrameInterpolation(
        sourceURL: URL,
        destURL: URL,
        multiplier: Int,
        slowMotion: Bool,
        onSubProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (sourceFPS: Double, outputFPS: Double) {
        try await SecurityScopedResourceAccess.withAccess(to: sourceURL) {
            let asset = AVURLAsset(url: sourceURL)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let duration = try await asset.load(.duration)
            let sourceFPS = max(1.0, Double(try await videoTrack.load(.nominalFrameRate)))
            let srcW = Int(abs(naturalSize.width).rounded())
            let srcH = Int(abs(naturalSize.height).rounded())
            guard srcW >= 64, srcH >= 64 else { throw StudioAdvancedEngineError.exportFailed }

            let numInterpArg = multiplier >= 4 ? 2 : 1
            let phases: [Float] = multiplier >= 4 ? [0.25, 0.5, 0.75] : [0.5]
            guard let config = VTLowLatencyFrameInterpolationConfiguration(
                frameWidth: srcW,
                frameHeight: srcH,
                numberOfInterpolatedFrames: numInterpArg
            ) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            let srcAttrs = mergedIOSurfaceAttributes(config.sourcePixelBufferAttributes, width: srcW, height: srcH)
            let dstAttrs = mergedIOSurfaceAttributes(config.destinationPixelBufferAttributes, width: srcW, height: srcH)

            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: srcAttrs)
            videoOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(videoOutput) else { throw StudioAdvancedEngineError.exportFailed }
            reader.add(videoOutput)

            let audioTrack = slowMotion ? nil : (try await asset.loadTracks(withMediaType: .audio).first)
            var audioOutput: AVAssetReaderTrackOutput?
            if let audioTrack {
                let ao = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                ao.alwaysCopiesSampleData = false
                if reader.canAdd(ao) {
                    reader.add(ao)
                    audioOutput = ao
                }
            }

            try? OutputPathUtilities.removeFileIfExists(at: destURL)
            let writer = try AVAssetWriter(outputURL: destURL, fileType: .mp4)
            let outputFPS = slowMotion ? sourceFPS : (sourceFPS * Double(multiplier))
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: srcW,
                AVVideoHeightKey: srcH,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: estimatedTargetBitrate(width: srcW, height: srcH, fps: outputFPS)
                ]
            ]
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.expectsMediaDataInRealTime = false
            videoInput.transform = preferredTransform
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: videoInput,
                sourcePixelBufferAttributes: dstAttrs
            )
            guard writer.canAdd(videoInput) else { throw StudioAdvancedEngineError.exportFailed }
            writer.add(videoInput)

            var audioInput: AVAssetWriterInput?
            if let audioTrack, audioOutput != nil {
                let formatHint = try await audioTrack.load(.formatDescriptions).first
                let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: formatHint)
                ai.expectsMediaDataInRealTime = false
                if writer.canAdd(ai) {
                    writer.add(ai)
                    audioInput = ai
                }
            }

            let processor = VTFrameProcessor()
            try processor.startSession(configuration: config)
            defer { processor.endSession() }

            guard reader.startReading(), writer.startWriting() else {
                throw StudioAdvancedEngineError.exportFailed
            }
            writer.startSession(atSourceTime: .zero)

            let totalSec = max(0.1, CMTimeGetSeconds(duration))
            let dstPool = try createPixelBufferPool(attributes: dstAttrs)
            let timeScaleFactor = slowMotion ? Double(multiplier) : 1.0

            var previousFrame: VTFrameProcessorFrame?
            var previousPTS: CMTime = .zero

            while let sampleBuffer = videoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let curBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
                let curPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                guard let curFrame = VTFrameProcessorFrame(buffer: curBuffer, presentationTimeStamp: curPTS) else {
                    continue
                }

                if let prevFrame = previousFrame {
                    let prevSec = CMTimeGetSeconds(previousPTS)
                    let curSec = CMTimeGetSeconds(curPTS)
                    let deltaSec = max(0.001, curSec - prevSec)

                    var dstBuffers: [CVPixelBuffer] = []
                    var dstFrames: [VTFrameProcessorFrame] = []
                    for phase in phases {
                        let outBuf = try allocatePixelBuffer(from: dstPool)
                        let interpSec = prevSec + deltaSec * Double(phase)
                        let interpTime = CMTime(seconds: interpSec, preferredTimescale: 6000)
                        if let outFrame = VTFrameProcessorFrame(buffer: outBuf, presentationTimeStamp: interpTime) {
                            dstBuffers.append(outBuf)
                            dstFrames.append(outFrame)
                        }
                    }

                    if dstFrames.count == phases.count,
                       let params = VTLowLatencyFrameInterpolationParameters(
                           sourceFrame: curFrame,
                           previousFrame: prevFrame,
                           interpolationPhase: phases,
                           destinationFrames: dstFrames
                       ) {
                        try await processFrame(processor: processor, parameters: params)
                        for (idx, phase) in phases.enumerated() {
                            let writeSec = (prevSec + deltaSec * Double(phase)) * timeScaleFactor
                            let writePTS = CMTime(seconds: writeSec, preferredTimescale: 6000)
                            try await waitUntilReady(videoInput)
                            adaptor.append(dstBuffers[idx], withPresentationTime: writePTS)
                        }
                    }
                }

                let curWritePTS = CMTime(seconds: CMTimeGetSeconds(curPTS) * timeScaleFactor, preferredTimescale: 6000)
                try await waitUntilReady(videoInput)
                adaptor.append(curBuffer, withPresentationTime: curWritePTS)

                previousFrame = curFrame
                previousPTS = curPTS
                onSubProgress?(min(0.95, max(0, CMTimeGetSeconds(curPTS) / totalSec)))
            }
            videoInput.markAsFinished()

            if let ao = audioOutput, let ai = audioInput {
                while let audioSample = ao.copyNextSampleBuffer() {
                    try Task.checkCancellation()
                    try await waitUntilReady(ai)
                    ai.append(audioSample)
                }
                ai.markAsFinished()
            }

            await writer.finishWriting()
            guard writer.status == .completed else {
                throw StudioAdvancedEngineError.exportFailed
            }
            onSubProgress?(1.0)
            return (sourceFPS, outputFPS)
        }
    }

    @available(macOS 26.0, iOS 26.0, *)
    private static func runVTTemporalDenoise(
        sourceURL: URL,
        destURL: URL,
        strength: Float,
        onSubProgress: (@Sendable (Double) -> Void)?
    ) async throws {
        try await SecurityScopedResourceAccess.withAccess(to: sourceURL) {
            let asset = AVURLAsset(url: sourceURL)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let duration = try await asset.load(.duration)
            let nominalFPS = max(1.0, Double(try await videoTrack.load(.nominalFrameRate)))
            let srcW = Int(abs(naturalSize.width).rounded())
            let srcH = Int(abs(naturalSize.height).rounded())
            guard srcW >= 64, srcH >= 64 else { throw StudioAdvancedEngineError.exportFailed }

            let supportedFormats = VTTemporalNoiseFilterConfiguration.supportedSourcePixelFormats
            let chosenPixelFormat: OSType = supportedFormats.first(where: {
                $0 == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                    || $0 == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            }) ?? supportedFormats.first ?? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

            guard let config = VTTemporalNoiseFilterConfiguration(
                frameWidth: srcW,
                frameHeight: srcH,
                sourcePixelFormat: chosenPixelFormat
            ) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            let maxPrev = max(0, min(config.previousFrameCount ?? 2, 4))
            let maxNext = max(0, min(config.nextFrameCount ?? 2, 4))
            let srcAttrs = mergedIOSurfaceAttributes(config.sourcePixelBufferAttributes, width: srcW, height: srcH, pixelFormat: chosenPixelFormat)
            let dstAttrs = mergedIOSurfaceAttributes(config.destinationPixelBufferAttributes, width: srcW, height: srcH, pixelFormat: chosenPixelFormat)

            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: srcAttrs)
            videoOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(videoOutput) else { throw StudioAdvancedEngineError.exportFailed }
            reader.add(videoOutput)

            let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
            var audioOutput: AVAssetReaderTrackOutput?
            if let audioTrack {
                let ao = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                ao.alwaysCopiesSampleData = false
                if reader.canAdd(ao) {
                    reader.add(ao)
                    audioOutput = ao
                }
            }

            try? OutputPathUtilities.removeFileIfExists(at: destURL)
            let writer = try AVAssetWriter(outputURL: destURL, fileType: .mp4)
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: srcW,
                AVVideoHeightKey: srcH,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: estimatedTargetBitrate(width: srcW, height: srcH, fps: nominalFPS)
                ]
            ]
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.expectsMediaDataInRealTime = false
            videoInput.transform = preferredTransform
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: videoInput,
                sourcePixelBufferAttributes: dstAttrs
            )
            guard writer.canAdd(videoInput) else { throw StudioAdvancedEngineError.exportFailed }
            writer.add(videoInput)

            var audioInput: AVAssetWriterInput?
            if let audioTrack, audioOutput != nil {
                let formatHint = try await audioTrack.load(.formatDescriptions).first
                let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: formatHint)
                ai.expectsMediaDataInRealTime = false
                if writer.canAdd(ai) {
                    writer.add(ai)
                    audioInput = ai
                }
            }

            let processor = VTFrameProcessor()
            try processor.startSession(configuration: config)
            defer { processor.endSession() }

            guard reader.startReading(), writer.startWriting() else {
                throw StudioAdvancedEngineError.exportFailed
            }
            writer.startSession(atSourceTime: .zero)

            let totalSec = max(0.1, CMTimeGetSeconds(duration))
            let dstPool = try createPixelBufferPool(attributes: dstAttrs)

            // Sliding temporal window: keep past frames + lookahead future frames
            var pastFrames: [VTFrameProcessorFrame] = []
            var pendingFrames: [VTFrameProcessorFrame] = []
            var isFirstFrame = true

            func flushOnePending() async throws {
                guard !pendingFrames.isEmpty else { return }
                let current = pendingFrames.removeFirst()
                let nexts = Array(pendingFrames.prefix(maxNext))
                let prevs = Array(pastFrames.suffix(maxPrev))
                let dstBuffer = try allocatePixelBuffer(from: dstPool)
                guard let dstFrame = VTFrameProcessorFrame(buffer: dstBuffer, presentationTimeStamp: current.presentationTimeStamp),
                      let params = VTTemporalNoiseFilterParameters(
                          sourceFrame: current,
                          nextFrames: nexts,
                          previousFrames: prevs,
                          destinationFrame: dstFrame,
                          filterStrength: strength,
                          hasDiscontinuity: isFirstFrame
                      ) else {
                    return
                }
                isFirstFrame = false
                try await processFrame(processor: processor, parameters: params)
                try await waitUntilReady(videoInput)
                adaptor.append(dstBuffer, withPresentationTime: current.presentationTimeStamp)
                pastFrames.append(current)
                if pastFrames.count > max(1, maxPrev) {
                    pastFrames.removeFirst(pastFrames.count - max(1, maxPrev))
                }
                onSubProgress?(min(0.95, max(0, CMTimeGetSeconds(current.presentationTimeStamp) / totalSec)))
            }

            while let sampleBuffer = videoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let buf = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                guard let frame = VTFrameProcessorFrame(buffer: buf, presentationTimeStamp: pts) else { continue }
                pendingFrames.append(frame)
                if pendingFrames.count > maxNext {
                    try await flushOnePending()
                }
            }
            while !pendingFrames.isEmpty {
                try Task.checkCancellation()
                try await flushOnePending()
            }
            videoInput.markAsFinished()

            if let ao = audioOutput, let ai = audioInput {
                while let audioSample = ao.copyNextSampleBuffer() {
                    try Task.checkCancellation()
                    try await waitUntilReady(ai)
                    ai.append(audioSample)
                }
                ai.markAsFinished()
            }

            await writer.finishWriting()
            guard writer.status == .completed else {
                throw StudioAdvancedEngineError.exportFailed
            }
            onSubProgress?(1.0)
        }
    }

    @available(macOS 26.0, iOS 26.0, *)
    private static func runVTMotionBlur(
        sourceURL: URL,
        destURL: URL,
        strength: Int,
        onSubProgress: (@Sendable (Double) -> Void)?
    ) async throws {
        try await SecurityScopedResourceAccess.withAccess(to: sourceURL) {
            let asset = AVURLAsset(url: sourceURL)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let duration = try await asset.load(.duration)
            let nominalFPS = max(1.0, Double(try await videoTrack.load(.nominalFrameRate)))
            let srcW = Int(abs(naturalSize.width).rounded())
            let srcH = Int(abs(naturalSize.height).rounded())
            guard srcW >= 64, srcH >= 64 else { throw StudioAdvancedEngineError.exportFailed }

            guard let config = VTMotionBlurConfiguration(
                frameWidth: srcW,
                frameHeight: srcH,
                usePrecomputedFlow: false,
                qualityPrioritization: .normal,
                revision: VTMotionBlurConfiguration.defaultRevision
            ) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            let srcAttrs = mergedIOSurfaceAttributes(config.sourcePixelBufferAttributes, width: srcW, height: srcH)
            let dstAttrs = mergedIOSurfaceAttributes(config.destinationPixelBufferAttributes, width: srcW, height: srcH)

            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: srcAttrs)
            videoOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(videoOutput) else { throw StudioAdvancedEngineError.exportFailed }
            reader.add(videoOutput)

            let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
            var audioOutput: AVAssetReaderTrackOutput?
            if let audioTrack {
                let ao = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                ao.alwaysCopiesSampleData = false
                if reader.canAdd(ao) {
                    reader.add(ao)
                    audioOutput = ao
                }
            }

            try? OutputPathUtilities.removeFileIfExists(at: destURL)
            let writer = try AVAssetWriter(outputURL: destURL, fileType: .mp4)
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: srcW,
                AVVideoHeightKey: srcH,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: estimatedTargetBitrate(width: srcW, height: srcH, fps: nominalFPS)
                ]
            ]
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.expectsMediaDataInRealTime = false
            videoInput.transform = preferredTransform
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: videoInput,
                sourcePixelBufferAttributes: dstAttrs
            )
            guard writer.canAdd(videoInput) else { throw StudioAdvancedEngineError.exportFailed }
            writer.add(videoInput)

            var audioInput: AVAssetWriterInput?
            if let audioTrack, audioOutput != nil {
                let formatHint = try await audioTrack.load(.formatDescriptions).first
                let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: formatHint)
                ai.expectsMediaDataInRealTime = false
                if writer.canAdd(ai) {
                    writer.add(ai)
                    audioInput = ai
                }
            }

            let processor = VTFrameProcessor()
            try processor.startSession(configuration: config)
            defer { processor.endSession() }

            guard reader.startReading(), writer.startWriting() else {
                throw StudioAdvancedEngineError.exportFailed
            }
            writer.startSession(atSourceTime: .zero)

            let totalSec = max(0.1, CMTimeGetSeconds(duration))
            let dstPool = try createPixelBufferPool(attributes: dstAttrs)

            var prevFrame: VTFrameProcessorFrame?
            var currentFrame: VTFrameProcessorFrame?

            func emit(current: VTFrameProcessorFrame, prev: VTFrameProcessorFrame?, next: VTFrameProcessorFrame?) async throws {
                let dstBuffer = try allocatePixelBuffer(from: dstPool)
                guard let dstFrame = VTFrameProcessorFrame(buffer: dstBuffer, presentationTimeStamp: current.presentationTimeStamp),
                      let params = VTMotionBlurParameters(
                          sourceFrame: current,
                          nextFrame: next,
                          previousFrame: prev,
                          nextOpticalFlow: nil,
                          previousOpticalFlow: nil,
                          motionBlurStrength: strength,
                          submissionMode: .sequential,
                          destinationFrame: dstFrame
                      ) else {
                    return
                }
                try await processFrame(processor: processor, parameters: params)
                try await waitUntilReady(videoInput)
                adaptor.append(dstBuffer, withPresentationTime: current.presentationTimeStamp)
                onSubProgress?(min(0.95, max(0, CMTimeGetSeconds(current.presentationTimeStamp) / totalSec)))
            }

            while let sampleBuffer = videoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let buf = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                guard let incoming = VTFrameProcessorFrame(buffer: buf, presentationTimeStamp: pts) else { continue }

                if let cur = currentFrame {
                    try await emit(current: cur, prev: prevFrame, next: incoming)
                    prevFrame = cur
                }
                currentFrame = incoming
            }
            if let last = currentFrame {
                try await emit(current: last, prev: prevFrame, next: nil)
            }
            videoInput.markAsFinished()

            if let ao = audioOutput, let ai = audioInput {
                while let audioSample = ao.copyNextSampleBuffer() {
                    try Task.checkCancellation()
                    try await waitUntilReady(ai)
                    ai.append(audioSample)
                }
                ai.markAsFinished()
            }

            await writer.finishWriting()
            guard writer.status == .completed else {
                throw StudioAdvancedEngineError.exportFailed
            }
            onSubProgress?(1.0)
        }
    }

    @available(macOS 26.0, iOS 26.0, *)
    private static func processFrame(
        processor: VTFrameProcessor,
        parameters: any VTFrameProcessorParameters
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            processor.process(parameters: parameters) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
    #endif

    // MARK: - Apple Vision Two-Pass Video Stabilization Implementation

    private static func runVisionVideoStabilization(
        sourceURL: URL,
        destURL: URL,
        smoothness: Double,
        onSubProgress: (@Sendable (Double) -> Void)?
    ) async throws -> Int {
        try await SecurityScopedResourceAccess.withAccess(to: sourceURL) {
            let asset = AVURLAsset(url: sourceURL)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let duration = try await asset.load(.duration)
            let nominalFPS = max(1.0, Double(try await videoTrack.load(.nominalFrameRate)))
            let srcW = Int(abs(naturalSize.width).rounded())
            let srcH = Int(abs(naturalSize.height).rounded())
            guard srcW >= 64, srcH >= 64 else { throw StudioAdvancedEngineError.exportFailed }

            let totalSec = max(0.1, CMTimeGetSeconds(duration))
            let ciContext = CIContext(options: [.useSoftwareRenderer: false])

            // Pass 1: Measure frame-to-frame translation via Apple Vision VNTranslationalImageRegistrationRequest
            let pass1Reader = try AVAssetReader(asset: asset)
            let pass1Output = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            pass1Output.alwaysCopiesSampleData = false
            guard pass1Reader.canAdd(pass1Output) else { throw StudioAdvancedEngineError.exportFailed }
            pass1Reader.add(pass1Output)
            guard pass1Reader.startReading() else { throw StudioAdvancedEngineError.exportFailed }

            let analysisScale: CGFloat = min(1.0, 320.0 / max(CGFloat(max(srcW, srcH)), 1.0))
            var cumX: [CGFloat] = []
            var cumY: [CGFloat] = []
            var runningX: CGFloat = 0
            var runningY: CGFloat = 0
            var prevCG: CGImage?

            while let sample = pass1Output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                let scaledCI = CIImage(cvPixelBuffer: pixelBuffer)
                    .transformed(by: CGAffineTransform(scaleX: analysisScale, y: analysisScale))
                guard let curCG = ciContext.createCGImage(scaledCI, from: scaledCI.extent) else {
                    cumX.append(runningX)
                    cumY.append(runningY)
                    continue
                }
                if let refCG = prevCG {
                    let request = VNTranslationalImageRegistrationRequest(targetedCGImage: curCG)
                    let handler = VNImageRequestHandler(cgImage: refCG, options: [:])
                    if (try? handler.perform([request])) != nil,
                       let obs = request.results?.first as? VNImageTranslationAlignmentObservation {
                        let dx = obs.alignmentTransform.tx / max(analysisScale, 0.01)
                        let dy = obs.alignmentTransform.ty / max(analysisScale, 0.01)
                        // Clamp wild outlier jumps (e.g. hard scene cuts)
                        let maxJump = CGFloat(min(srcW, srcH)) * 0.08
                        if abs(dx) <= maxJump && abs(dy) <= maxJump {
                            runningX += dx
                            runningY += dy
                        }
                    }
                }
                cumX.append(runningX)
                cumY.append(runningY)
                prevCG = curCG
                onSubProgress?(min(0.45, max(0, (CMTimeGetSeconds(pts) / totalSec) * 0.45)))
            }

            let frameCount = cumX.count
            guard frameCount >= 2 else { throw StudioAdvancedEngineError.exportFailed }

            // Compute Gaussian-smoothed camera trajectory and per-frame counter-shake offsets
            let radius = max(4, Int((Double(nominalFPS) * (0.35 + smoothness * 0.65)).rounded()))
            let maxShiftX = CGFloat(srcW) * 0.06
            let maxShiftY = CGFloat(srcH) * 0.06
            var corrX = [CGFloat](repeating: 0, count: frameCount)
            var corrY = [CGFloat](repeating: 0, count: frameCount)
            var peakNormShift: CGFloat = 0

            for i in 0..<frameCount {
                let lo = max(0, i - radius)
                let hi = min(frameCount - 1, i + radius)
                var wSum: CGFloat = 0
                var sx: CGFloat = 0
                var sy: CGFloat = 0
                let sigma = max(1.0, CGFloat(radius) * 0.5)
                for j in lo...hi {
                    let dist = CGFloat(j - i)
                    let w = exp(-(dist * dist) / (2 * sigma * sigma))
                    sx += cumX[j] * w
                    sy += cumY[j] * w
                    wSum += w
                }
                let smoothX = sx / max(wSum, 0.0001)
                let smoothY = sy / max(wSum, 0.0001)
                let dx = max(-maxShiftX, min(maxShiftX, smoothX - cumX[i]))
                let dy = max(-maxShiftY, min(maxShiftY, smoothY - cumY[i]))
                corrX[i] = dx
                corrY[i] = dy
                peakNormShift = max(peakNormShift, abs(dx) / CGFloat(srcW), abs(dy) / CGFloat(srcH))
            }

            // Adaptive subtle zoom crop so stabilized edges never show black borders
            let zoomFactor: CGFloat = min(1.16, 1.0 + peakNormShift * 2.1 + 0.015)

            // Pass 2: Render stabilized frames via Metal CoreImage + AVAssetWriter with audio passthrough
            let pass2Reader = try AVAssetReader(asset: asset)
            let pass2VideoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            pass2VideoOutput.alwaysCopiesSampleData = false
            guard pass2Reader.canAdd(pass2VideoOutput) else { throw StudioAdvancedEngineError.exportFailed }
            pass2Reader.add(pass2VideoOutput)

            let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
            var audioOutput: AVAssetReaderTrackOutput?
            if let audioTrack {
                let ao = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                ao.alwaysCopiesSampleData = false
                if pass2Reader.canAdd(ao) {
                    pass2Reader.add(ao)
                    audioOutput = ao
                }
            }

            try? OutputPathUtilities.removeFileIfExists(at: destURL)
            let writer = try AVAssetWriter(outputURL: destURL, fileType: .mp4)
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: srcW,
                AVVideoHeightKey: srcH,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: estimatedTargetBitrate(width: srcW, height: srcH, fps: nominalFPS)
                ]
            ]
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.expectsMediaDataInRealTime = false
            videoInput.transform = preferredTransform
            let dstAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: srcW,
                kCVPixelBufferHeightKey as String: srcH,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: videoInput,
                sourcePixelBufferAttributes: dstAttrs
            )
            guard writer.canAdd(videoInput) else { throw StudioAdvancedEngineError.exportFailed }
            writer.add(videoInput)

            var audioInput: AVAssetWriterInput?
            if let audioTrack, audioOutput != nil {
                let formatHint = try await audioTrack.load(.formatDescriptions).first
                let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: formatHint)
                ai.expectsMediaDataInRealTime = false
                if writer.canAdd(ai) {
                    writer.add(ai)
                    audioInput = ai
                }
            }

            guard pass2Reader.startReading(), writer.startWriting() else {
                throw StudioAdvancedEngineError.exportFailed
            }
            writer.startSession(atSourceTime: .zero)

            let dstPool = try createPixelBufferPool(attributes: dstAttrs)
            let canvasRect = CGRect(x: 0, y: 0, width: srcW, height: srcH)
            let cx = CGFloat(srcW) * 0.5
            let cy = CGFloat(srcH) * 0.5
            var frameIndex = 0

            while let sample = pass2VideoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                let idx = min(frameIndex, frameCount - 1)
                frameIndex += 1

                let dx = corrX[idx]
                let dy = corrY[idx]
                let transform = CGAffineTransform(translationX: -cx, y: -cy)
                    .concatenating(CGAffineTransform(scaleX: zoomFactor, y: zoomFactor))
                    .concatenating(CGAffineTransform(translationX: cx + dx, y: cy + dy))

                let base = CIImage(cvPixelBuffer: pixelBuffer).clampedToExtent()
                let stabilized = base.transformed(by: transform).cropped(to: canvasRect)
                let dstBuffer = try allocatePixelBuffer(from: dstPool)
                ciContext.render(stabilized, to: dstBuffer)

                try await waitUntilReady(videoInput)
                adaptor.append(dstBuffer, withPresentationTime: pts)
                onSubProgress?(0.45 + min(0.50, max(0, (CMTimeGetSeconds(pts) / totalSec) * 0.50)))
            }
            videoInput.markAsFinished()

            if let ao = audioOutput, let ai = audioInput {
                while let audioSample = ao.copyNextSampleBuffer() {
                    try Task.checkCancellation()
                    try await waitUntilReady(ai)
                    ai.append(audioSample)
                }
                ai.markAsFinished()
            }

            await writer.finishWriting()
            guard writer.status == .completed else {
                throw StudioAdvancedEngineError.exportFailed
            }
            onSubProgress?(1.0)
            return frameIndex
        }
    }

    // MARK: - CoreImage Metal Video Upscale Fallback

    private static func runCoreImageVideoUpscaleFallback(
        sourceURL: URL,
        destURL: URL,
        scaleFactor: CGFloat,
        onSubProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (width: Int, height: Int) {
        try await SecurityScopedResourceAccess.withAccess(to: sourceURL) {
            let asset = AVURLAsset(url: sourceURL)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let oriented = naturalSize.applying(preferredTransform)
            let baseW = max(2, abs(oriented.width))
            let baseH = max(2, abs(oriented.height))
            // Cap fallback render dimensions to 4K UHD (3840) to prevent GPU OOM
            let maxSide = max(baseW, baseH)
            let effectiveScale = min(scaleFactor, 3840.0 / max(maxSide, 1.0))
            let outW = max(2, Int((baseW * effectiveScale).rounded()) & ~1)
            let outH = max(2, Int((baseH * effectiveScale).rounded()) & ~1)
            let renderSize = CGSize(width: outW, height: outH)

            let videoComp = try await AVMutableVideoComposition.videoComposition(
                with: asset,
                applyingCIFiltersWithHandler: { request in
                    var image = request.sourceImage
                    if let lanczos = CIFilter(name: "CILanczosScaleTransform") {
                        lanczos.setValue(image, forKey: kCIInputImageKey)
                        lanczos.setValue(effectiveScale, forKey: kCIInputScaleKey)
                        lanczos.setValue(1.0, forKey: kCIInputAspectRatioKey)
                        if let out = lanczos.outputImage { image = out }
                    }
                    if let sharp = CIFilter(name: "CIUnsharpMask") {
                        sharp.setValue(image, forKey: kCIInputImageKey)
                        sharp.setValue(1.5, forKey: kCIInputRadiusKey)
                        sharp.setValue(0.38, forKey: kCIInputIntensityKey)
                        if let out = sharp.outputImage { image = out }
                    }
                    request.finish(with: image.cropped(to: CGRect(origin: .zero, size: renderSize)), context: nil)
                }
            )
            videoComp.renderSize = renderSize

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            onSubProgress?(1.0)
            return (outW, outH)
        }
    }

    // MARK: - Shared PixelBuffer, Pool & File Utilities

    private static func mergedIOSurfaceAttributes(
        _ base: [String: Any],
        width: Int,
        height: Int,
        pixelFormat: OSType? = nil
    ) -> [String: Any] {
        var attrs = base
        attrs[kCVPixelBufferWidthKey as String] = width
        attrs[kCVPixelBufferHeightKey as String] = height
        if attrs[kCVPixelBufferIOSurfacePropertiesKey as String] == nil {
            attrs[kCVPixelBufferIOSurfacePropertiesKey as String] = [:]
        }
        if let pixelFormat {
            attrs[kCVPixelBufferPixelFormatTypeKey as String] = pixelFormat
        }
        return attrs
    }

    private static func createPixelBufferPool(attributes: [String: Any]) throws -> CVPixelBufferPool {
        var pool: CVPixelBufferPool?
        let status = CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
        guard status == kCVReturnSuccess, let pool else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return pool
    }

    private static func allocatePixelBuffer(from pool: CVPixelBufferPool) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        guard status == kCVReturnSuccess, let buffer else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return buffer
    }

    private static func waitUntilReady(_ input: AVAssetWriterInput) async throws {
        while !input.isReadyForMoreMediaData {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(4))
        }
    }

    private static func estimatedTargetBitrate(width: Int, height: Int, fps: Double) -> Int {
        let pixels = Double(max(1, width * height))
        let fpsFactor = max(0.5, min(fps / 30.0, 4.0))
        // ~12 Mbps for 1080p30, ~36 Mbps for 4K30, scaled cleanly for 60/120fps
        let raw = pixels * 5.8 * fpsFactor
        return Int(max(2_500_000, min(raw, 80_000_000)))
    }

    private static func studioOutputDirectory() throws -> URL {
        let dir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
    }

    private static func materialize(
        _ file: IntentFile,
        fallbackExtension: String
    ) throws -> (url: URL, ownsTemp: Bool) {
        if let fileURL = file.fileURL {
            return (fileURL, false)
        }
        let ext = URL(filePath: file.filename).pathExtension.isEmpty
            ? (file.type?.preferredFilenameExtension ?? fallbackExtension)
            : URL(filePath: file.filename).pathExtension
        let tempURL = URL.temporaryDirectory.appending(
            path: "studio_vt_in_\(UUID().uuidString.prefix(8)).\(ext)",
            directoryHint: .notDirectory
        )
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    private static func safeStem(from filename: String, fallback: String) -> String {
        let stem = URL(filePath: filename).deletingPathExtension().lastPathComponent
        return stem.isEmpty ? fallback : stem
    }

    private static func makeOutputFile(url: URL, filename: String) -> StudioOutputFile {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        let ext = url.pathExtension.uppercased()
        return StudioOutputFile(
            url: url,
            filename: filename,
            sizeBytes: size,
            fileExtension: ext.isEmpty ? "MP4" : ext
        )
    }
}
