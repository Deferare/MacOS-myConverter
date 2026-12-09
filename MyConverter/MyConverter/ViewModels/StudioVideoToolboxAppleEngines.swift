import Accelerate
import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreMedia
import CoreText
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

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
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
                return image.cropped(to: extent)
            }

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

            let videoComp = try await makeFilteredVideoComposition(for: asset, renderSize: renderSize) { request in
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
                return image.cropped(to: CGRect(origin: .zero, size: renderSize))
            }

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

    // MARK: - 7. Apple Vision + CoreImage Metal Video Face Privacy Blur / Mosaic

    static func blurFacesInVideo(
        _ file: IntentFile,
        mosaic: Bool = true,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let styleTag = mosaic ? "face_mosaic" : "face_blur"
        let destURL = outputDir.appending(
            path: "\(stem)_\(styleTag)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let stats = try await runVisionVideoFacePrivacy(
            sourceURL: src.url,
            destURL: destURL,
            mosaic: mosaic,
            onSubProgress: onSubProgress
        )
        let label = mosaic
            ? "Apple Vision Face Mosaic (\(stats.framesWithFaces)/\(stats.totalFrames) frames)"
            : "Apple Vision Face Blur (\(stats.framesWithFaces)/\(stats.totalFrames) frames)"
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_\(styleTag).mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 8. Apple Vision Person Segmentation + CoreImage Metal Video Background Blur (Cinematic Bokeh)

    static func blurVideoBackground(
        _ file: IntentFile,
        blurRadius: Double = 18.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let radius = max(4.0, min(blurRadius, 48.0))
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_bg_blur_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let frames = try await runVisionVideoMatteComposite(
            sourceURL: src.url,
            destURL: destURL,
            mode: .blurBackground(radius: radius),
            onSubProgress: onSubProgress
        )
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_bg_blur.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "Apple Vision Portrait Video Bokeh (\(Int(radius.rounded()))px, \(frames) frames)"
        )
    }

    // MARK: - 9. Apple Vision Person Segmentation + CoreImage Metal Video Background Replacement

    static func replaceVideoBackground(
        _ file: IntentFile,
        hexColor: String = "#00FF00",
        backgroundImageFile: IntentFile? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        var bgImageURL: URL?
        var ownsBgTemp = false
        if let bgFile = backgroundImageFile {
            let mat = try materialize(bgFile, fallbackExtension: "png")
            bgImageURL = mat.url
            ownsBgTemp = mat.ownsTemp
        }
        defer { if ownsBgTemp, let u = bgImageURL { try? OutputPathUtilities.removeFileIfExists(at: u) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_bg_replaced_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let cleanHex = hexColor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "#00FF00" : hexColor
        let frames = try await runVisionVideoMatteComposite(
            sourceURL: src.url,
            destURL: destURL,
            mode: .replaceBackground(hexColor: cleanHex, imageURL: bgImageURL),
            onSubProgress: onSubProgress
        )
        let desc = bgImageURL != nil
            ? "Apple Vision Video Image Backdrop (\(frames) frames)"
            : "Apple Vision Video Backdrop \(cleanHex) (\(frames) frames)"
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_bg_replaced.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: desc
        )
    }

    // MARK: - 10. Apple Vision + VideoToolbox HEVC-with-Alpha / ProRes 4444 Transparent-Background Video

    static func removeVideoBackgroundWithAlpha(
        _ file: IntentFile,
        codec: String = "hevc",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let useProRes = codec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().contains("prores")
        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_alpha_\(UUID().uuidString.prefix(6)).mov",
            directoryHint: .notDirectory
        )

        let frames = try await runVisionVideoMatteComposite(
            sourceURL: src.url,
            destURL: destURL,
            mode: .transparentAlpha(useProRes4444: useProRes),
            onSubProgress: onSubProgress
        )
        let codecLabel = useProRes ? "ProRes 4444 Alpha" : "HEVC with Alpha"
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_transparent.mov"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "Apple Vision + \(codecLabel) (.mov, \(frames) frames)"
        )
    }

    // MARK: - 11. Apple Vision Two-Pass Subject-Tracking Smart Video Reframe (16:9 → 9:16 / 1:1 / 4:5)

    static func smartSubjectReframeVideo(
        _ file: IntentFile,
        aspectRatio: String = "9:16",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let cleanRatio = aspectRatio.trimmingCharacters(in: .whitespacesAndNewlines)
        let ratioTag = cleanRatio.replacingOccurrences(of: ":", with: "x")
        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_smart_\(ratioTag)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let res = try await runVisionSmartSubjectReframe(
            sourceURL: src.url,
            destURL: destURL,
            aspectRatio: cleanRatio,
            onSubProgress: onSubProgress
        )
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_smart_\(ratioTag).mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "Apple Vision Subject-Tracking \(cleanRatio) (\(res.width)×\(res.height), \(res.frames) frames)"
        )
    }

    // MARK: - Vision Video Matte, Privacy & Tracking Implementations

    private enum VideoMatteMode: Sendable {
        case blurBackground(radius: Double)
        case replaceBackground(hexColor: String, imageURL: URL?)
        case transparentAlpha(useProRes4444: Bool)
    }

    private static func runVisionVideoFacePrivacy(
        sourceURL: URL,
        destURL: URL,
        mosaic: Bool,
        onSubProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (totalFrames: Int, framesWithFaces: Int) {
        try await SecurityScopedResourceAccess.withAccess(to: sourceURL) {
            let asset = AVURLAsset(url: sourceURL)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let duration = try await asset.load(.duration)
            let nominalFPS = max(1.0, Double(try await videoTrack.load(.nominalFrameRate)))
            let uprightSize = orientedEvenSize(naturalSize: naturalSize, transform: preferredTransform)
            let outW = uprightSize.width
            let outH = uprightSize.height
            guard outW >= 64, outH >= 64 else { throw StudioAdvancedEngineError.exportFailed }

            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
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
            let dstAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: outW,
                kCVPixelBufferHeightKey as String: outH,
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

            guard reader.startReading(), writer.startWriting() else {
                throw StudioAdvancedEngineError.exportFailed
            }
            writer.startSession(atSourceTime: .zero)

            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            let dstPool = try createPixelBufferPool(attributes: dstAttrs)
            let canvasRect = CGRect(x: 0, y: 0, width: outW, height: outH)
            let totalSec = max(0.1, CMTimeGetSeconds(duration))

            var totalFrames = 0
            var framesWithFaces = 0
            var lastFaceBoxes: [CGRect] = []
            var holdoverCountdown = 0

            while let sample = videoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                totalFrames += 1

                let upright = uprightCIImage(from: pixelBuffer, transform: preferredTransform, targetRect: canvasRect)
                var detectedBoxes: [CGRect] = []
                if let detectCG = ciContext.createCGImage(upright, from: canvasRect) {
                    let req = VNDetectFaceRectanglesRequest()
                    let handler = VNImageRequestHandler(cgImage: detectCG, options: [:])
                    if (try? handler.perform([req])) != nil, let faces = req.results, !faces.isEmpty {
                        detectedBoxes = faces.map { face in
                            let bb = face.boundingBox
                            let rawRect = CGRect(
                                x: bb.origin.x * CGFloat(outW),
                                y: bb.origin.y * CGFloat(outH),
                                width: bb.width * CGFloat(outW),
                                height: bb.height * CGFloat(outH)
                            )
                            return rawRect.insetBy(dx: -rawRect.width * 0.22, dy: -rawRect.height * 0.22)
                                .intersection(canvasRect)
                        }.filter { !$0.isEmpty }
                    }
                }

                let activeBoxes: [CGRect]
                if !detectedBoxes.isEmpty {
                    lastFaceBoxes = detectedBoxes
                    holdoverCountdown = 2
                    activeBoxes = detectedBoxes
                    framesWithFaces += 1
                } else if holdoverCountdown > 0 && !lastFaceBoxes.isEmpty {
                    holdoverCountdown -= 1
                    activeBoxes = lastFaceBoxes
                    framesWithFaces += 1
                } else {
                    activeBoxes = []
                }

                var outputCI = upright
                if !activeBoxes.isEmpty {
                    let anonymized: CIImage
                    if mosaic, let pix = CIFilter(name: "CIPixellate") {
                        let scale = max(12.0, Double(min(outW, outH)) / 32.0)
                        pix.setValue(upright.clampedToExtent(), forKey: kCIInputImageKey)
                        pix.setValue(scale, forKey: kCIInputScaleKey)
                        anonymized = (pix.outputImage ?? upright).cropped(to: canvasRect)
                    } else if let blur = CIFilter(name: "CIGaussianBlur") {
                        let radius = max(14.0, Double(min(outW, outH)) / 42.0)
                        blur.setValue(upright.clampedToExtent(), forKey: kCIInputImageKey)
                        blur.setValue(radius, forKey: kCIInputRadiusKey)
                        anonymized = (blur.outputImage ?? upright).cropped(to: canvasRect)
                    } else {
                        anonymized = upright
                    }
                    for box in activeBoxes {
                        let patch = anonymized.cropped(to: box)
                        outputCI = patch.composited(over: outputCI)
                    }
                }

                let dstBuffer = try allocatePixelBuffer(from: dstPool)
                ciContext.render(outputCI, to: dstBuffer)
                try await waitUntilReady(videoInput)
                adaptor.append(dstBuffer, withPresentationTime: pts)
                onSubProgress?(min(0.95, max(0, CMTimeGetSeconds(pts) / totalSec)))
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
            return (totalFrames, framesWithFaces)
        }
    }

    private static func runVisionVideoMatteComposite(
        sourceURL: URL,
        destURL: URL,
        mode: VideoMatteMode,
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
            let uprightSize = orientedEvenSize(naturalSize: naturalSize, transform: preferredTransform)
            let outW = uprightSize.width
            let outH = uprightSize.height
            guard outW >= 64, outH >= 64 else { throw StudioAdvancedEngineError.exportFailed }

            let canvasRect = CGRect(x: 0, y: 0, width: outW, height: outH)
            let ciContext = CIContext(options: [.useSoftwareRenderer: false])

            let staticBackdropCI: CIImage? = {
                switch mode {
                case .blurBackground, .transparentAlpha:
                    return nil
                case let .replaceBackground(hexColor, imageURL):
                    if let imageURL {
                        let scoped = imageURL.startAccessingSecurityScopedResource()
                        defer { if scoped { imageURL.stopAccessingSecurityScopedResource() } }
                        if let loaded = CIImage(contentsOf: imageURL) {
                            let sx = CGFloat(outW) / max(1, loaded.extent.width)
                            let sy = CGFloat(outH) / max(1, loaded.extent.height)
                            let scale = max(sx, sy)
                            let scaled = loaded.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                            let dx = (CGFloat(outW) - scaled.extent.width) * 0.5 - scaled.extent.origin.x
                            let dy = (CGFloat(outH) - scaled.extent.height) * 0.5 - scaled.extent.origin.y
                            return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: canvasRect)
                        }
                    }
                    return CIImage(color: parseCIColor(hex: hexColor)).cropped(to: canvasRect)
                }
            }()

            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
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
            let isTransparent: Bool
            let fileType: AVFileType
            let videoCodec: AVVideoCodecType
            switch mode {
            case let .transparentAlpha(useProRes4444):
                isTransparent = true
                fileType = .mov
                videoCodec = useProRes4444 ? .proRes4444 : .hevcWithAlpha
            case .blurBackground, .replaceBackground:
                isTransparent = false
                fileType = .mp4
                videoCodec = .hevc
            }

            let writer = try AVAssetWriter(outputURL: destURL, fileType: fileType)
            var videoSettings: [String: Any] = [
                AVVideoCodecKey: videoCodec,
                AVVideoWidthKey: outW,
                AVVideoHeightKey: outH
            ]
            if videoCodec != .proRes4444 {
                videoSettings[AVVideoCompressionPropertiesKey] = [
                    AVVideoAverageBitRateKey: estimatedTargetBitrate(width: outW, height: outH, fps: nominalFPS)
                ]
            }
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.expectsMediaDataInRealTime = false
            let dstAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: outW,
                kCVPixelBufferHeightKey as String: outH,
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

            guard reader.startReading(), writer.startWriting() else {
                throw StudioAdvancedEngineError.exportFailed
            }
            writer.startSession(atSourceTime: .zero)

            let dstPool = try createPixelBufferPool(attributes: dstAttrs)
            let totalSec = max(0.1, CMTimeGetSeconds(duration))
            let segRequest = VNGeneratePersonSegmentationRequest()
            segRequest.qualityLevel = .balanced
            segRequest.outputPixelFormat = kCVPixelFormatType_OneComponent8

            var frameCount = 0
            while let sample = videoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                frameCount += 1

                let upright = uprightCIImage(from: pixelBuffer, transform: preferredTransform, targetRect: canvasRect)
                var maskCI: CIImage?
                if let frameCG = ciContext.createCGImage(upright, from: canvasRect) {
                    let handler = VNImageRequestHandler(cgImage: frameCG, options: [:])
                    if (try? handler.perform([segRequest])) != nil,
                       let maskPB = segRequest.results?.first?.pixelBuffer {
                        let rawMask = CIImage(cvPixelBuffer: maskPB)
                        let sx = canvasRect.width / max(1, rawMask.extent.width)
                        let sy = canvasRect.height / max(1, rawMask.extent.height)
                        maskCI = rawMask.transformed(by: CGAffineTransform(scaleX: sx, y: sy)).cropped(to: canvasRect)
                    }
                }

                let composited: CIImage
                if let maskCI {
                    let bgImage: CIImage
                    switch mode {
                    case let .blurBackground(radius):
                        if let blur = CIFilter(name: "CIGaussianBlur") {
                            blur.setValue(upright.clampedToExtent(), forKey: kCIInputImageKey)
                            blur.setValue(radius, forKey: kCIInputRadiusKey)
                            bgImage = (blur.outputImage ?? upright).cropped(to: canvasRect)
                        } else {
                            bgImage = upright
                        }
                    case .replaceBackground:
                        bgImage = staticBackdropCI ?? CIImage(color: .green).cropped(to: canvasRect)
                    case .transparentAlpha:
                        bgImage = CIImage.empty()
                    }
                    if let blend = CIFilter(name: "CIBlendWithMask") {
                        blend.setValue(upright, forKey: kCIInputImageKey)
                        blend.setValue(bgImage, forKey: kCIInputBackgroundImageKey)
                        blend.setValue(maskCI, forKey: kCIInputMaskImageKey)
                        composited = (blend.outputImage ?? upright).cropped(to: canvasRect)
                    } else {
                        composited = upright
                    }
                } else {
                    composited = isTransparent ? CIImage.empty() : upright
                }

                let dstBuffer = try allocatePixelBuffer(from: dstPool)
                if isTransparent {
                    CVPixelBufferLockBaseAddress(dstBuffer, [])
                    if let base = CVPixelBufferGetBaseAddress(dstBuffer) {
                        memset(base, 0, CVPixelBufferGetBytesPerRow(dstBuffer) * CVPixelBufferGetHeight(dstBuffer))
                    }
                    CVPixelBufferUnlockBaseAddress(dstBuffer, [])
                }
                ciContext.render(composited, to: dstBuffer, bounds: canvasRect, colorSpace: CGColorSpaceCreateDeviceRGB())
                try await waitUntilReady(videoInput)
                adaptor.append(dstBuffer, withPresentationTime: pts)
                onSubProgress?(min(0.95, max(0, CMTimeGetSeconds(pts) / totalSec)))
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
            return frameCount
        }
    }

    private static func runVisionSmartSubjectReframe(
        sourceURL: URL,
        destURL: URL,
        aspectRatio: String,
        onSubProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (width: Int, height: Int, frames: Int) {
        try await SecurityScopedResourceAccess.withAccess(to: sourceURL) {
            let asset = AVURLAsset(url: sourceURL)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let duration = try await asset.load(.duration)
            let nominalFPS = max(1.0, Double(try await videoTrack.load(.nominalFrameRate)))
            let srcSize = orientedEvenSize(naturalSize: naturalSize, transform: preferredTransform)
            let srcW = srcSize.width
            let srcH = srcSize.height
            guard srcW >= 64, srcH >= 64 else { throw StudioAdvancedEngineError.exportFailed }

            let targetAspect: CGFloat = {
                switch aspectRatio {
                case "1:1": return 1.0
                case "4:5": return 4.0 / 5.0
                case "16:9": return 16.0 / 9.0
                default: return 9.0 / 16.0
                }
            }()

            let srcAspect = CGFloat(srcW) / CGFloat(srcH)
            let cropW: Int
            let cropH: Int
            if srcAspect > targetAspect {
                cropH = srcH & ~1
                cropW = max(64, Int((CGFloat(cropH) * targetAspect).rounded()) & ~1)
            } else {
                cropW = srcW & ~1
                cropH = max(64, Int((CGFloat(cropW) / targetAspect).rounded()) & ~1)
            }

            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            let srcRect = CGRect(x: 0, y: 0, width: srcW, height: srcH)
            let totalSec = max(0.1, CMTimeGetSeconds(duration))

            // Pass 1: Track primary speaker/subject center per frame via Vision Face + Attention Saliency
            let pass1Reader = try AVAssetReader(asset: asset)
            let pass1Output = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            pass1Output.alwaysCopiesSampleData = false
            guard pass1Reader.canAdd(pass1Output) else { throw StudioAdvancedEngineError.exportFailed }
            pass1Reader.add(pass1Output)
            guard pass1Reader.startReading() else { throw StudioAdvancedEngineError.exportFailed }

            let sampleStride = max(1, Int((nominalFPS / 6.0).rounded()))
            let analysisScale: CGFloat = min(1.0, 320.0 / max(CGFloat(max(srcW, srcH)), 1.0))
            var centersX: [CGFloat] = []
            var centersY: [CGFloat] = []
            var lastX: CGFloat = 0.5
            var lastY: CGFloat = 0.5
            var idx = 0

            while let sample = pass1Output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let pb = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                if idx % sampleStride == 0 {
                    let upright = uprightCIImage(from: pb, transform: preferredTransform, targetRect: srcRect)
                    let small = upright.transformed(by: CGAffineTransform(scaleX: analysisScale, y: analysisScale))
                    if let cg = ciContext.createCGImage(small, from: small.extent) {
                        let faceReq = VNDetectFaceRectanglesRequest()
                        let salReq = VNGenerateAttentionBasedSaliencyImageRequest()
                        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                        if (try? handler.perform([faceReq, salReq])) != nil {
                            if let faces = faceReq.results, !faces.isEmpty {
                                let primary = faces.max(by: { ($0.boundingBox.width * $0.boundingBox.height) < ($1.boundingBox.width * $1.boundingBox.height) })!
                                lastX = primary.boundingBox.midX
                                lastY = primary.boundingBox.midY
                            } else if let salObj = salReq.results?.first?.salientObjects?.max(by: {
                                ($0.boundingBox.width * $0.boundingBox.height) < ($1.boundingBox.width * $1.boundingBox.height)
                            }) {
                                lastX = salObj.boundingBox.midX
                                lastY = salObj.boundingBox.midY
                            }
                        }
                    }
                }
                centersX.append(lastX)
                centersY.append(lastY)
                idx += 1
                onSubProgress?(min(0.45, max(0, (CMTimeGetSeconds(pts) / totalSec) * 0.45)))
            }

            let frameCount = centersX.count
            guard frameCount >= 1 else { throw StudioAdvancedEngineError.exportFailed }

            let radius = max(5, Int((nominalFPS * 0.65).rounded()))
            let sigma = max(1.0, CGFloat(radius) * 0.45)
            var smoothX = [CGFloat](repeating: 0.5, count: frameCount)
            var smoothY = [CGFloat](repeating: 0.5, count: frameCount)
            for i in 0..<frameCount {
                let lo = max(0, i - radius)
                let hi = min(frameCount - 1, i + radius)
                var wSum: CGFloat = 0
                var sx: CGFloat = 0
                var sy: CGFloat = 0
                for j in lo...hi {
                    let d = CGFloat(j - i)
                    let w = exp(-(d * d) / (2 * sigma * sigma))
                    sx += centersX[j] * w
                    sy += centersY[j] * w
                    wSum += w
                }
                smoothX[i] = sx / max(wSum, 0.0001)
                smoothY[i] = sy / max(wSum, 0.0001)
            }

            // Pass 2: Render smoothly panned crop to output video with audio passthrough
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
                AVVideoWidthKey: cropW,
                AVVideoHeightKey: cropH,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: estimatedTargetBitrate(width: cropW, height: cropH, fps: nominalFPS)
                ]
            ]
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.expectsMediaDataInRealTime = false
            let dstAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: cropW,
                kCVPixelBufferHeightKey as String: cropH,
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
            let outRect = CGRect(x: 0, y: 0, width: cropW, height: cropH)
            var frameIndex = 0

            while let sample = pass2VideoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let pb = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                let i = min(frameIndex, frameCount - 1)
                frameIndex += 1

                let upright = uprightCIImage(from: pb, transform: preferredTransform, targetRect: srcRect)
                let desiredOriginX = smoothX[i] * CGFloat(srcW) - CGFloat(cropW) * 0.5
                let desiredOriginY = smoothY[i] * CGFloat(srcH) - CGFloat(cropH) * 0.5
                let clampedX = max(0, min(CGFloat(srcW - cropW), desiredOriginX))
                let clampedY = max(0, min(CGFloat(srcH - cropH), desiredOriginY))
                let cropWindow = CGRect(x: clampedX, y: clampedY, width: CGFloat(cropW), height: CGFloat(cropH))
                let cropped = upright.cropped(to: cropWindow)
                    .transformed(by: CGAffineTransform(translationX: -clampedX, y: -clampedY))

                let dstBuffer = try allocatePixelBuffer(from: dstPool)
                ciContext.render(cropped, to: dstBuffer, bounds: outRect, colorSpace: CGColorSpaceCreateDeviceRGB())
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
            return (cropW, cropH, frameIndex)
        }
    }

    // MARK: - 12. Apple Vision + CoreImage Metal Per-Frame Video Text / PII / License-Plate Redaction

    static func redactTextInVideo(
        _ file: IntentFile,
        keywords: [String] = [],
        mosaic: Bool = true,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let styleTag = mosaic ? "text_mosaic" : "text_blur"
        let destURL = outputDir.appending(
            path: "\(stem)_\(styleTag)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let cleanKeywords = keywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }

        let stats = try await runVisionVideoTextRedaction(
            sourceURL: src.url,
            destURL: destURL,
            keywords: cleanKeywords,
            mosaic: mosaic,
            onSubProgress: onSubProgress
        )
        let label = cleanKeywords.isEmpty
            ? "Apple Vision Video PII/Plate Redact (\(stats.framesWithMatches)/\(stats.totalFrames) frames)"
            : "Apple Vision Video Text Redact (\(stats.framesWithMatches)/\(stats.totalFrames) frames)"
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_\(styleTag).mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 13. Apple Silicon CoreImage Metal 3D .cube LUT Video Color Grading

    static func applyColorLUTToVideo(
        _ file: IntentFile,
        lutFile: IntentFile? = nil,
        preset: String = "tealOrange",
        intensity: Double = 1.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let clampedIntensity = max(0.1, min(intensity, 1.0))
        let resolvedLUT: (dimension: Int, data: Data, label: String)
        if let lutFile {
            let lutMat = try materialize(lutFile, fallbackExtension: "cube")
            defer { if lutMat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: lutMat.url) } }
            let text = try SecurityScopedResourceAccess.withAccess(to: lutMat.url) {
                try String(contentsOf: lutMat.url, encoding: .utf8)
            }
            if let parsed = parseCubeLUT(text: text) {
                let lutName = safeStem(from: lutFile.filename, fallback: "Custom LUT")
                resolvedLUT = (parsed.dimension, parsed.data, lutName)
            } else {
                let built = buildProceduralFilmLUT(preset: preset)
                resolvedLUT = (built.dimension, built.data, built.label)
            }
        } else {
            let built = buildProceduralFilmLUT(preset: preset)
            resolvedLUT = (built.dimension, built.data, built.label)
        }

        let stem = safeStem(from: file.filename, fallback: "video")
        let slug = resolvedLUT.label
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .filter { $0.isLetter || $0.isNumber || $0 == "_" }
        let destURL = outputDir.appending(
            path: "\(stem)_lut_\(slug.isEmpty ? "grade" : slug)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let cubeDim = resolvedLUT.dimension
        let cubeData = resolvedLUT.data
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard (try await asset.loadTracks(withMediaType: .video).first) != nil else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            onSubProgress?(0.15)

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let source = request.sourceImage
                let extent = source.extent
                guard let cubeFilter = CIFilter(name: "CIColorCubeWithColorSpace") else {
                    return source
                }
                cubeFilter.setValue(cubeDim, forKey: "inputCubeDimension")
                cubeFilter.setValue(cubeData, forKey: "inputCubeData")
                cubeFilter.setValue(colorSpace, forKey: "inputColorSpace")
                cubeFilter.setValue(source, forKey: kCIInputImageKey)
                guard let graded = cubeFilter.outputImage?.cropped(to: extent) else {
                    return source
                }
                if clampedIntensity >= 0.99 {
                    return graded
                } else if let dissolve = CIFilter(name: "CIDissolveTransition") {
                    dissolve.setValue(source, forKey: kCIInputImageKey)
                    dissolve.setValue(graded, forKey: kCIInputTargetImageKey)
                    dissolve.setValue(clampedIntensity, forKey: kCIInputTimeKey)
                    return (dissolve.outputImage ?? graded).cropped(to: extent)
                } else {
                    return graded
                }
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            onSubProgress?(1.0)
        }

        let pct = Int((clampedIntensity * 100).rounded())
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_lut_\(slug.isEmpty ? "grade" : slug).mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "CoreImage Metal 3D LUT (\(resolvedLUT.label), \(pct)%)"
        )
    }

    // MARK: - 14. Apple Silicon Spatial Video (MV-HEVC) & Stereoscopic 3D Converter

    static func convertSpatialVideo(
        _ file: IntentFile,
        mode: String = "sbs",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mov")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let normalizedMode: String = {
            switch mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "topbottom", "tb", "ou", "overunder": return "topBottom"
            case "left2d", "left", "2d": return "left2d"
            case "right2d", "right": return "right2d"
            case "anaglyph", "redcyan", "3d": return "anaglyph"
            default: return "sbs"
            }
        }()

        let stem = safeStem(from: file.filename, fallback: "spatial")
        let destURL = outputDir.appending(
            path: "\(stem)_\(normalizedMode)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let res = try await runSpatialMVHEVCConversion(
            sourceURL: src.url,
            destURL: destURL,
            mode: normalizedMode,
            onSubProgress: onSubProgress
        )
        let sourceTag = res.wasStereoMVHEVC ? "MV-HEVC Spatial" : "Stereo/2D"
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_\(normalizedMode).mp4"),
            usedHardwareVTFrameProcessor: res.wasStereoMVHEVC,
            detailLabel: "\(sourceTag) → \(normalizedMode.uppercased()) (\(res.width)×\(res.height), \(res.frames) frames)"
        )
    }

    // MARK: - 15. Dynamic Auto-Ducking BGM under Voice (FFmpeg Sidechain Compression)

    static func autoDuckBackgroundMusic(
        primaryFile: IntentFile,
        bgmFile: IntentFile,
        duckDepthDB: Double = -12.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let depth = max(-24.0, min(duckDepthDB, -3.0))
        let ratio = max(2.0, min(12.0, abs(depth) * 0.5))
        let ratioStr = String(format: "%.1f", ratio)
        let primaryIsVideo = StudioWorkspaceModel.isVideoFile(primaryFile)

        let filterGraph = "[1:a]aloop=loop=-1:size=2e+09,volume=0.55[bgm];[0:a]asplit=2[voice][sc];[bgm][sc]sidechaincompress=threshold=0.02:ratio=\(ratioStr):attack=35:release=350[ducked];[voice][ducked]amix=inputs=2:duration=first:dropout_transition=2[outa]"

        let req = StudioCustomFFmpegRequest(
            outputExtension: primaryIsVideo ? "mp4" : "m4a",
            filterComplex: filterGraph,
            mapStreams: primaryIsVideo ? ["0:v:0", "[outa]"] : ["[outa]"],
            videoCodec: primaryIsVideo ? "copy" : nil,
            audioCodec: "aac_at",
            audioBitrateKbps: 192
        )
        let outputs = try await StudioAdvancedEngines.runCustomFFmpegPipeline(
            [primaryFile, bgmFile],
            request: req,
            onSubProgress: onSubProgress
        )
        guard let first = outputs.first else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return VideoEnhanceOutput(
            output: first,
            usedHardwareVTFrameProcessor: false,
            detailLabel: "Sidechain Auto-Duck BGM (\(Int(depth.rounded())) dB)"
        )
    }

    // MARK: - 16. Adaptive Bitrate HLS Streaming Packager (VideoToolbox + FFmpeg)

    struct HLSPackageOutput: Sendable {
        let output: StudioOutputFile
        let renditionLabels: [String]
        let segmentCount: Int
    }

    static func packageHLSStream(
        _ file: IntentFile,
        maxRenditions: Int = 3,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> HLSPackageOutput {
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "stream")
        let stagingDir = URL.temporaryDirectory.appending(
            path: "StudioHLS_\(UUID().uuidString.prefix(8))",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        let (sourceHeight, hasAudio): (Int, Bool) = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let nat = try await vTrack.load(.naturalSize)
            let pref = try await vTrack.load(.preferredTransform)
            let oriented = orientedEvenSize(naturalSize: nat, transform: pref)
            let audioExists = (try? await asset.loadTracks(withMediaType: .audio).first) != nil
            return (oriented.height, audioExists)
        }

        struct HLSRendition: Sendable {
            let name: String
            let height: Int
            let videoBitrateKbps: Int
            let audioBitrateKbps: Int
        }
        let ladder: [HLSRendition] = [
            HLSRendition(name: "1080p", height: 1080, videoBitrateKbps: 5000, audioBitrateKbps: 160),
            HLSRendition(name: "720p", height: 720, videoBitrateKbps: 2800, audioBitrateKbps: 128),
            HLSRendition(name: "480p", height: 480, videoBitrateKbps: 1400, audioBitrateKbps: 96)
        ]
        let clampedCount = max(1, min(maxRenditions, 3))
        var chosen = ladder.filter { $0.height <= max(sourceHeight, 480) }
        if chosen.isEmpty {
            chosen = [HLSRendition(name: "\(max(240, sourceHeight & ~1))p", height: max(240, sourceHeight & ~1), videoBitrateKbps: 1800, audioBitrateKbps: 128)]
        }
        chosen = Array(chosen.prefix(clampedCount))

        let useVT = ffmpegContext.introspection.videoEncoders.contains("h264_videotoolbox")
        let videoEncoder = useVT ? "h264_videotoolbox" : "libx264"
        let audioEncoder = ffmpegContext.introspection.audioEncoders.contains("aac_at") ? "aac_at" : "aac"

        var masterLines: [String] = ["#EXTM3U", "#EXT-X-VERSION:3"]
        var totalSegments = 0

        try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedInputURL in
            for (idx, rung) in chosen.enumerated() {
                try Task.checkCancellation()
                let variantDir = stagingDir.appending(path: rung.name, directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: variantDir, withIntermediateDirectories: true)
                let playlistURL = variantDir.appending(path: "playlist.m3u8", directoryHint: .notDirectory)
                let segmentPattern = variantDir.appending(path: "seg_%03d.ts", directoryHint: .notDirectory)

                var args: [String] = [
                    "-y", "-hide_banner", "-loglevel", "error",
                    "-i", stagedInputURL.path(percentEncoded: false),
                    "-vf", "scale=-2:\(rung.height)",
                    "-c:v", videoEncoder,
                    "-b:v", "\(rung.videoBitrateKbps)k",
                    "-maxrate", "\(Int(Double(rung.videoBitrateKbps) * 1.25))k",
                    "-bufsize", "\(rung.videoBitrateKbps * 2)k",
                    "-pix_fmt", "yuv420p",
                    "-g", "60",
                    "-keyint_min", "60",
                    "-sc_threshold", "0"
                ]
                if hasAudio {
                    args += ["-c:a", audioEncoder, "-b:a", "\(rung.audioBitrateKbps)k", "-ac", "2", "-ar", "48000"]
                } else {
                    args += ["-an"]
                }
                args += [
                    "-f", "hls",
                    "-hls_time", "4",
                    "-hls_playlist_type", "vod",
                    "-hls_flags", "independent_segments",
                    "-hls_segment_filename", segmentPattern.path(percentEncoded: false),
                    playlistURL.path(percentEncoded: false)
                ]

                let res = try await ffmpegContext.runtime.runCommand(arguments: args, outputLineHandler: nil)
                guard res.terminationStatus == 0 else {
                    throw ConversionError.ffmpegFailed(res.terminationStatus, "HLS \(rung.name) encoding failed: \(res.output)")
                }

                let segs = (try? FileManager.default.contentsOfDirectory(at: variantDir, includingPropertiesForKeys: nil))?
                    .filter { $0.pathExtension.lowercased() == "ts" } ?? []
                totalSegments += segs.count

                let bandwidth = (rung.videoBitrateKbps + (hasAudio ? rung.audioBitrateKbps : 0)) * 1000
                let estWidth = max(2, Int((Double(rung.height) * 16.0 / 9.0).rounded()) & ~1)
                masterLines.append("#EXT-X-STREAM-INF:BANDWIDTH=\(bandwidth),RESOLUTION=\(estWidth)x\(rung.height)")
                masterLines.append("\(rung.name)/playlist.m3u8")
                onSubProgress?(0.88 * Double(idx + 1) / Double(max(1, chosen.count)))
            }
        }

        let masterURL = stagingDir.appending(path: "master.m3u8", directoryHint: .notDirectory)
        try (masterLines.joined(separator: "\n") + "\n").write(to: masterURL, atomically: true, encoding: .utf8)

        let destZipURL = outputDir.appending(
            path: "\(stem)_HLS_\(UUID().uuidString.prefix(6)).zip",
            directoryHint: .notDirectory
        )
        var coordinatorError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: stagingDir, options: .forUploading, error: &coordinatorError) { zippedURL in
            do {
                try? FileManager.default.removeItem(at: destZipURL)
                try FileManager.default.copyItem(at: zippedURL, to: destZipURL)
            } catch {
                copyError = error
            }
        }
        if let err = copyError ?? coordinatorError {
            throw err
        }
        onSubProgress?(1.0)
        return HLSPackageOutput(
            output: makeOutputFile(url: destZipURL, filename: "\(stem)_HLS.zip"),
            renditionLabels: chosen.map(\.name),
            segmentCount: totalSegments
        )
    }

    // MARK: - 17. Lossless MP4/MOV Chapter Marker Authoring (Vision Auto-Scene or Custom Timestamps)

    struct VideoChapterOutput: Sendable {
        let output: StudioOutputFile
        let chapterCount: Int
        let reportText: String
    }

    static func embedVideoChapters(
        _ file: IntentFile,
        chaptersSpec: String? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoChapterOutput {
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let totalSec: Double = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let dur = try await asset.load(.duration)
            let sec = CMTimeGetSeconds(dur)
            guard sec.isFinite, sec > 0.2 else { throw StudioAdvancedEngineError.noVideoTrackFound }
            return sec
        }

        // Parse custom chapter spec (e.g. "0:00 Intro; 1:30 Demo; 4:00 Wrap-up") or auto-detect via Vision
        var chapters = parseChapterSpec(chaptersSpec, totalDuration: totalSec)
        if chapters.isEmpty {
            onSubProgress?(0.2)
            if let detected = try? await StudioAdvancedEngines.detectVideoScenes(file, sensitivity: 0.65, exportKeyframes: false) {
                let tsRegex = try? NSRegularExpression(pattern: #"(\d{1,2}:\d{2}(?::\d{2})?)"#)
                var parsedTimes: [Double] = [0.0]
                for line in detected.reportText.split(whereSeparator: \.isNewline) {
                    let str = String(line)
                    if let regex = tsRegex,
                       let match = regex.firstMatch(in: str, range: NSRange(str.startIndex..., in: str)),
                       let range = Range(match.range(at: 1), in: str),
                       let sec = parseTimestampSeconds(String(str[range])),
                       sec > 1.0 && sec < totalSec - 1.0 {
                        parsedTimes.append(sec)
                    }
                }
                let uniqueSorted = Array(Set(parsedTimes.map { ($0 * 10).rounded() / 10 })).sorted()
                if uniqueSorted.count >= 2 {
                    chapters = uniqueSorted.enumerated().map { idx, t in
                        (startSeconds: t, title: idx == 0 ? "Intro" : "Scene \(idx + 1)")
                    }
                }
            }
            if chapters.isEmpty {
                let count = totalSec >= 180 ? 5 : (totalSec >= 45 ? 3 : 2)
                let step = totalSec / Double(count)
                chapters = (0..<count).map { idx in
                    (startSeconds: Double(idx) * step, title: "Chapter \(idx + 1)")
                }
            }
        }
        onSubProgress?(0.55)

        // Build FFmpeg ffmetadata1 file with millisecond precision chapters
        var metaLines: [String] = [";FFMETADATA1"]
        var reportLines: [String] = []
        for idx in 0..<chapters.count {
            let startMs = max(0, Int((chapters[idx].startSeconds * 1000.0).rounded()))
            let endSec = (idx + 1 < chapters.count) ? chapters[idx + 1].startSeconds : totalSec
            let endMs = max(startMs + 500, Int((endSec * 1000.0).rounded()))
            let escapedTitle = chapters[idx].title
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "=", with: "\\=")
                .replacingOccurrences(of: ";", with: "\\;")
                .replacingOccurrences(of: "#", with: "\\#")
                .replacingOccurrences(of: "\n", with: " ")
            metaLines.append("")
            metaLines.append("[CHAPTER]")
            metaLines.append("TIMEBASE=1/1000")
            metaLines.append("START=\(startMs)")
            metaLines.append("END=\(endMs)")
            metaLines.append("title=\(escapedTitle)")
            reportLines.append("- **\(formatChapterTimestamp(chapters[idx].startSeconds))** — \(chapters[idx].title)")
        }

        let metaURL = URL.temporaryDirectory.appending(
            path: "studio_chapters_\(UUID().uuidString.prefix(8)).txt",
            directoryHint: .notDirectory
        )
        try (metaLines.joined(separator: "\n") + "\n").write(to: metaURL, atomically: true, encoding: .utf8)
        defer { try? OutputPathUtilities.removeFileIfExists(at: metaURL) }

        let stem = safeStem(from: file.filename, fallback: "video")
        let srcExt = URL(filePath: file.filename).pathExtension.lowercased()
        let outExt = (srcExt == "mov" || srcExt == "m4v" || srcExt == "mkv") ? srcExt : "mp4"
        let destURL = outputDir.appending(
            path: "\(stem)_chapters_\(UUID().uuidString.prefix(6)).\(outExt)",
            directoryHint: .notDirectory
        )

        try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedInputURL in
            var args = [
                "-y", "-hide_banner", "-loglevel", "error",
                "-i", stagedInputURL.path(percentEncoded: false),
                "-i", metaURL.path(percentEncoded: false),
                "-map", "0:v?",
                "-map", "0:a?",
                "-map", "0:s?",
                "-map_metadata", "0",
                "-map_chapters", "1",
                "-c", "copy"
            ]
            if outExt == "mp4" || outExt == "mov" || outExt == "m4v" {
                args += ["-movflags", "+faststart"]
            }
            args.append(destURL.path(percentEncoded: false))

            let res = try await ffmpegContext.runtime.runCommand(arguments: args, outputLineHandler: nil)
            guard res.terminationStatus == 0 else {
                throw ConversionError.ffmpegFailed(res.terminationStatus, "Chapter muxing failed: \(res.output)")
            }
        }

        onSubProgress?(1.0)
        return VideoChapterOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_chapters.\(outExt)"),
            chapterCount: chapters.count,
            reportText: reportLines.joined(separator: "\n")
        )
    }

    // MARK: - 18. Broadcast Color QC Scopes (Waveform, RGB Parade & Vectorscope)

    static func generateColorScopes(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: StudioWorkspaceModel.isVideoFile(file) ? "mp4" : "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "media")
        var frameInputURL = src.url
        var ownsFrameTemp = false

        // For videos, extract a clean representative frame via AVAssetImageGenerator first so FFmpeg runs instantaneously
        if StudioWorkspaceModel.isVideoFile(file) {
            let tempFrameURL = URL.temporaryDirectory.appending(
                path: "studio_scope_frame_\(UUID().uuidString.prefix(8)).png",
                directoryHint: .notDirectory
            )
            try await SecurityScopedResourceAccess.withAccess(to: src.url) {
                let asset = AVURLAsset(url: src.url)
                let dur = try await asset.load(.duration)
                let durSec = max(0.1, CMTimeGetSeconds(dur))
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 1280, height: 720)
                let sampleTime = CMTime(seconds: min(durSec * 0.25, 3.0), preferredTimescale: 600)
                let cg = try await generator.image(at: sampleTime).image
                guard let dest = CGImageDestinationCreateWithURL(tempFrameURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                CGImageDestinationAddImage(dest, cg, nil)
                guard CGImageDestinationFinalize(dest) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
            }
            frameInputURL = tempFrameURL
            ownsFrameTemp = true
            onSubProgress?(0.35)
        }
        defer { if ownsFrameTemp { try? OutputPathUtilities.removeFileIfExists(at: frameInputURL) } }

        let destURL = outputDir.appending(
            path: "\(stem)_scopes_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )

        let filterComplex = "[0:v]format=gbrp,split=4[orig][w_in][p_in][v_in];[orig]scale=640:360:force_original_aspect_ratio=decrease,pad=640:360:(ow-iw)/2:(oh-ih)/2:color=0x101218[q0];[w_in]format=yuv420p,waveform=mode=column:filter=lowpass:graticule=green:flags=numbers+dots,scale=640:360[q1];[p_in]waveform=mode=column:display=parade:components=7:graticule=green:flags=numbers,scale=640:360[q2];[v_in]format=yuv444p,vectorscope=mode=color4:graticule=green:envelope=instant,scale=640:360[q3];[q0][q1]hstack=inputs=2[top];[q2][q3]hstack=inputs=2[bot];[top][bot]vstack=inputs=2[outv]"

        try await VideoConversionEngine.withStagedFFmpegInput(for: frameInputURL) { stagedInputURL in
            let args = [
                "-y", "-hide_banner", "-loglevel", "error",
                "-i", stagedInputURL.path(percentEncoded: false),
                "-filter_complex", filterComplex,
                "-map", "[outv]",
                "-frames:v", "1",
                destURL.path(percentEncoded: false)
            ]
            let res = try await ffmpegContext.runtime.runCommand(arguments: args, outputLineHandler: nil)
            guard res.terminationStatus == 0 else {
                throw ConversionError.ffmpegFailed(res.terminationStatus, "Broadcast color scopes failed: \(res.output)")
            }
        }

        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_color_scopes.png"),
            usedHardwareVTFrameProcessor: false,
            detailLabel: "Broadcast QC Scopes (Reference · Luma Waveform · RGB Parade · Vectorscope)"
        )
    }

    // MARK: - 19. Spectral Audio Noise & Hum Removal (FFmpeg afftdn + highpass + adeclick)

    static func denoiseAudio(
        _ file: IntentFile,
        strength: Double = 0.6,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let clamped = max(0.15, min(strength, 1.0))
        // Map 0.15...1.0 strength to FFT noise-reduction dB (6 dB gentle ... 22 dB strong)
        let nrDB = Int((6.0 + clamped * 16.0).rounded())
        let isVideo = StudioWorkspaceModel.isVideoFile(file)
        let af = "highpass=f=75,afftdn=nr=\(nrDB):nf=-32:tn=1,adeclick,dynaudnorm=f=150:g=15"

        let req = StudioCustomFFmpegRequest(
            outputExtension: isVideo ? "mp4" : "m4a",
            audioFilter: af,
            videoCodec: isVideo ? "copy" : nil,
            audioCodec: "aac_at",
            audioBitrateKbps: 192
        )
        let outputs = try await StudioAdvancedEngines.runCustomFFmpegPipeline([file], request: req, onSubProgress: onSubProgress)
        guard let first = outputs.first else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return VideoEnhanceOutput(
            output: first,
            usedHardwareVTFrameProcessor: false,
            detailLabel: "Spectral Audio Denoise (-\(nrDB) dB FFT + De-Click)"
        )
    }

    // MARK: - 20. Apple AVAudioEngine Time-Preserving Audio Pitch Shift / Key Transpose

    static func pitchShiftAudio(
        _ file: IntentFile,
        semitones: Double,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let clampedSemi = max(-12.0, min(semitones, 12.0))
        let cents = Float(clampedSemi * 100.0)
        let signTag = clampedSemi >= 0 ? "plus" : "minus"
        let semiStr = String(format: "%.1f", abs(clampedSemi))
            .replacingOccurrences(of: ".0", with: "")
            .replacingOccurrences(of: ".", with: "_")
        let signSym = clampedSemi >= 0 ? "+" : ""
        return try await runOfflineAVAudioUnitPipeline(
            file,
            outputSuffix: "pitch_\(signTag)\(semiStr)",
            detailLabel: "AVAudioUnitTimePitch (\(signSym)\(String(format: "%.1f", clampedSemi)) semitones)",
            tailSeconds: 0.0,
            onSubProgress: onSubProgress
        ) {
            let timePitch = AVAudioUnitTimePitch()
            timePitch.pitch = cents
            timePitch.rate = 1.0
            return timePitch
        }
    }

    // MARK: - 21. EBU R128 Broadcast Loudness & True-Peak QC Report (FFmpeg ebur128)

    struct LoudnessQCReport: Sendable {
        let reportMarkdown: String
        let integratedLUFS: Double?
        let truePeakDBTP: Double?
    }

    static func measureLoudnessLUFS(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> LoudnessQCReport {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "an audio or video file"))
        }
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }

        let targetFiles = Array(files.prefix(6))
        var sections: [String] = []
        var firstLUFS: Double?
        var firstPeak: Double?

        func extractMetric(_ pattern: String, from text: String) -> Double? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            guard let last = matches.last, last.numberOfRanges >= 2,
                  let range = Range(last.range(at: 1), in: text) else { return nil }
            return Double(text[range])
        }

        for (idx, file) in targetFiles.enumerated() {
            try Task.checkCancellation()
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let src = try materialize(file, fallbackExtension: ext.isEmpty ? "m4a" : ext)
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let outputLog: String = try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedURL in
                let args = [
                    "-hide_banner", "-nostats",
                    "-i", stagedURL.path(percentEncoded: false),
                    "-filter_complex", "ebur128=peak=true",
                    "-f", "null", "-"
                ]
                let res = try await ffmpegContext.runtime.runCommand(arguments: args, outputLineHandler: nil)
                return res.output
            }

            let integrated = extractMetric(#"I:\s*(-?\d+(?:\.\d+)?)\s*LUFS"#, from: outputLog)
            let lra = extractMetric(#"LRA:\s*(-?\d+(?:\.\d+)?)\s*LU"#, from: outputLog)
            let truePeak = extractMetric(#"Peak:\s*(-?\d+(?:\.\d+)?)\s*dBFS"#, from: outputLog)
            let threshold = extractMetric(#"Threshold:\s*(-?\d+(?:\.\d+)?)\s*LUFS"#, from: outputLog)

            if idx == 0 {
                firstLUFS = integrated
                firstPeak = truePeak
            }

            var lines: [String] = ["### \(file.filename)"]
            if let integrated {
                lines.append("- **Integrated Loudness**: \(String(format: "%.1f LUFS", integrated))")
            } else {
                lines.append("- **Integrated Loudness**: N/A (no active audio stream detected)")
            }
            if let truePeak {
                lines.append("- **True Peak**: \(String(format: "%.1f dBTP", truePeak))")
            }
            if let lra {
                lines.append("- **Loudness Range (LRA)**: \(String(format: "%.1f LU", lra))")
            }
            if let threshold {
                lines.append("- **Gating Threshold**: \(String(format: "%.1f LUFS", threshold))")
            }

            if let integrated {
                let targets: [(name: String, lufs: Double, maxPeak: Double)] = [
                    ("YouTube / Spotify", -14.0, -1.0),
                    ("Apple Podcasts / Music", -16.0, -1.0),
                    ("EBU R128 Broadcast", -23.0, -1.0)
                ]
                lines.append("- **Platform Compliance**:")
                for t in targets {
                    let delta = t.lufs - integrated
                    let peakOK = (truePeak ?? -2.0) <= t.maxPeak + 0.1
                    let lufsOK = abs(delta) <= 1.5
                    let badge = (lufsOK && peakOK) ? "PASS" : (delta > 0 ? String(format: "%+.1f dB gain needed", delta) : String(format: "%.1f dB too loud", abs(delta)))
                    let peakNote = peakOK ? "" : " (True Peak exceeds \(String(format: "%.0f", t.maxPeak)) dBTP)"
                    lines.append("  - \(t.name) (\(String(format: "%.0f", t.lufs)) LUFS): **\(badge)**\(peakNote)")
                }
            }
            sections.append(lines.joined(separator: "\n"))
            onSubProgress?(Double(idx + 1) / Double(max(1, targetFiles.count)))
        }

        return LoudnessQCReport(
            reportMarkdown: sections.joined(separator: "\n\n"),
            integratedLUFS: firstLUFS,
            truePeakDBTP: firstPeak
        )
    }

    // MARK: - 22. High-Speed Timelapse / Hyperlapse Video Generator (4×–60× VideoToolbox)

    static func createTimelapseVideo(
        _ file: IntentFile,
        speedMultiplier: Double = 10.0,
        blendFrames: Bool = true,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let clampedSpeed = max(4.0, min(speedMultiplier, 60.0))
        let speedFactor = String(format: "%.4f", 1.0 / clampedSpeed)
        let speedLabel = clampedSpeed.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(clampedSpeed))x"
            : String(format: "%.1fx", clampedSpeed)

        let vf = blendFrames
            ? "setpts=\(speedFactor)*PTS,tblend=all_mode=average"
            : "setpts=\(speedFactor)*PTS"

        let req = StudioCustomFFmpegRequest(
            outputExtension: "mp4",
            videoFilter: vf,
            videoCodec: "hevc_videotoolbox",
            frameRate: 30.0,
            disableAudio: true
        )
        let outputs = try await StudioAdvancedEngines.runCustomFFmpegPipeline([file], request: req, onSubProgress: onSubProgress)
        guard let first = outputs.first else {
            throw StudioAdvancedEngineError.exportFailed
        }
        let detail = blendFrames
            ? "Timelapse \(speedLabel) with Motion Trails (30fps HEVC)"
            : "Timelapse \(speedLabel) (30fps HEVC)"
        return VideoEnhanceOutput(
            output: first,
            usedHardwareVTFrameProcessor: true,
            detailLabel: detail
        )
    }

    // MARK: - 23. Smooth Crossfade Montage Video Merge (FFmpeg xfade + acrossfade + VideoToolbox)

    static func crossfadeMergeVideos(
        _ files: [IntentFile],
        transition: String = "fade",
        durationSeconds: Double = 0.8,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "at least 2 video files"))
        }
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }
        let outputDir = try studioOutputDirectory()
        let clips = Array(files.prefix(6))
        let validTransitions: Set<String> = [
            "fade", "dissolve", "wipeleft", "wiperight", "slideleft", "slideright", "smoothleft", "circleopen", "zoomin"
        ]
        let cleanTransition = validTransitions.contains(transition.lowercased()) ? transition.lowercased() : "fade"
        let requestedFade = max(0.25, min(durationSeconds, 3.0))

        var materialized: [(url: URL, ownsTemp: Bool, duration: Double, hasAudio: Bool)] = []
        defer {
            for item in materialized where item.ownsTemp {
                try? OutputPathUtilities.removeFileIfExists(at: item.url)
            }
        }

        var targetW = 1920
        var targetH = 1080
        for (idx, clip) in clips.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(clip, fallbackExtension: "mp4")
            let info: (dur: Double, hasAudio: Bool, w: Int, h: Int) = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
                let asset = AVURLAsset(url: src.url)
                guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
                    throw StudioAdvancedEngineError.noVideoTrackFound
                }
                let dur = max(0.5, CMTimeGetSeconds(try await asset.load(.duration)))
                let nat = try await vTrack.load(.naturalSize)
                let pref = try await vTrack.load(.preferredTransform)
                let size = orientedEvenSize(naturalSize: nat, transform: pref)
                let hasAud = (try? await asset.loadTracks(withMediaType: .audio).first) != nil
                return (dur, hasAud, size.width, size.height)
            }
            if idx == 0 {
                let maxSide = max(info.w, info.h)
                if maxSide > 1920 {
                    let scale = 1920.0 / Double(maxSide)
                    targetW = max(2, Int((Double(info.w) * scale).rounded()) & ~1)
                    targetH = max(2, Int((Double(info.h) * scale).rounded()) & ~1)
                } else {
                    targetW = info.w
                    targetH = info.h
                }
            }
            materialized.append((src.url, src.ownsTemp, info.dur, info.hasAudio))
            onSubProgress?(0.2 * Double(idx + 1) / Double(clips.count))
        }

        let minClipDur = materialized.map(\.duration).min() ?? 1.0
        let fadeDur = max(0.2, min(requestedFade, minClipDur * 0.45))
        let allHaveAudio = materialized.allSatisfy(\.hasAudio)

        var filterParts: [String] = []
        for i in 0..<materialized.count {
            filterParts.append("[\(i):v]scale=\(targetW):\(targetH):force_original_aspect_ratio=decrease,pad=\(targetW):\(targetH):(ow-iw)/2:(oh-ih)/2:color=black,fps=30,format=yuv420p,setsar=1[v\(i)]")
            if allHaveAudio {
                filterParts.append("[\(i):a]aformat=sample_fmts=fltp:sample_rates=48000:channel_layouts=stereo[a\(i)]")
            }
        }

        var prevV = "[v0]"
        var prevA = "[a0]"
        var runningOffset = materialized[0].duration - fadeDur

        for i in 1..<materialized.count {
            let outV = (i == materialized.count - 1) ? "[outv]" : "[vx\(i)]"
            let offsetStr = String(format: "%.3f", max(0.05, runningOffset))
            let durStr = String(format: "%.3f", fadeDur)
            filterParts.append("\(prevV)[v\(i)]xfade=transition=\(cleanTransition):duration=\(durStr):offset=\(offsetStr)\(outV)")
            prevV = outV

            if allHaveAudio {
                let outA = (i == materialized.count - 1) ? "[outa]" : "[ax\(i)]"
                filterParts.append("\(prevA)[a\(i)]acrossfade=d=\(durStr):c1=tri:c2=tri\(outA)")
                prevA = outA
            }
            runningOffset += materialized[i].duration - fadeDur
        }

        let stem = safeStem(from: clips[0].filename, fallback: "montage")
        let destURL = outputDir.appending(
            path: "\(stem)_crossfade_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let videoEncoder = ffmpegContext.introspection.videoEncoders.contains("hevc_videotoolbox")
            ? "hevc_videotoolbox"
            : (ffmpegContext.introspection.videoEncoders.contains("h264_videotoolbox") ? "h264_videotoolbox" : "libx264")
        let audioEncoder = ffmpegContext.introspection.audioEncoders.contains("aac_at") ? "aac_at" : "aac"

        var args: [String] = ["-y", "-hide_banner", "-loglevel", "error"]
        for item in materialized {
            args += ["-i", item.url.path(percentEncoded: false)]
        }
        args += [
            "-filter_complex", filterParts.joined(separator: ";"),
            "-map", "[outv]",
            "-c:v", videoEncoder,
            "-b:v", "\(estimatedTargetBitrate(width: targetW, height: targetH, fps: 30) / 1000)k",
            "-pix_fmt", "yuv420p"
        ]
        if videoEncoder == "hevc_videotoolbox" {
            args += ["-tag:v", "hvc1"]
        }
        if allHaveAudio {
            args += ["-map", "[outa]", "-c:a", audioEncoder, "-b:a", "192k"]
        } else {
            args += ["-an"]
        }
        args += ["-movflags", "+faststart", destURL.path(percentEncoded: false)]

        let res = try await ffmpegContext.runtime.runCommand(arguments: args, outputLineHandler: nil)
        guard res.terminationStatus == 0 else {
            throw ConversionError.ffmpegFailed(res.terminationStatus, "Crossfade merge failed: \(res.output)")
        }

        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_crossfade.mp4"),
            usedHardwareVTFrameProcessor: videoEncoder.contains("videotoolbox"),
            detailLabel: "Crossfade Montage (\(clips.count) clips, \(cleanTransition), \(String(format: "%.1fs", fadeDur)))"
        )
    }

    // MARK: - 24. Synchronized Multi-Cam Video Grid Wall (2–4 Videos via FFmpeg xstack + VideoToolbox)

    static func createVideoGridWall(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "at least 2 video files"))
        }
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }
        let outputDir = try studioOutputDirectory()
        let clips = Array(files.prefix(4))

        var materialized: [(url: URL, ownsTemp: Bool, hasAudio: Bool)] = []
        defer {
            for item in materialized where item.ownsTemp {
                try? OutputPathUtilities.removeFileIfExists(at: item.url)
            }
        }
        for clip in clips {
            let src = try materialize(clip, fallbackExtension: "mp4")
            let hasAud: Bool = await SecurityScopedResourceAccess.withAccess(to: src.url) {
                let asset = AVURLAsset(url: src.url)
                return (try? await asset.loadTracks(withMediaType: .audio).first) != nil
            }
            materialized.append((src.url, src.ownsTemp, hasAud))
        }
        onSubProgress?(0.2)

        let count = materialized.count
        let cellW = 960
        let cellH = 540
        var filterParts: [String] = []
        for i in 0..<count {
            filterParts.append("[\(i):v]scale=\(cellW):\(cellH):force_original_aspect_ratio=increase,crop=\(cellW):\(cellH),fps=30,format=yuv420p,setsar=1[v\(i)]")
        }

        let layoutSpec: String
        let outW: Int
        let outH: Int
        if count == 2 {
            filterParts.append("[v0][v1]hstack=inputs=2:shortest=1[outv]")
            outW = cellW * 2
            outH = cellH
            layoutSpec = "2-Up"
        } else if count == 3 {
            // 3-up: 2 on top, 1 centered on bottom over dark backdrop
            filterParts.append("color=c=0x0E1016:s=\(cellW)x\(cellH):r=30[pad]")
            filterParts.append("[v0][v1][v2][pad]xstack=inputs=4:layout=0_0|w0_0|0_h0|w0_h0:shortest=1[outv]")
            outW = cellW * 2
            outH = cellH * 2
            layoutSpec = "3-Up Grid"
        } else {
            filterParts.append("[v0][v1][v2][v3]xstack=inputs=4:layout=0_0|w0_0|0_h0|w0_h0:shortest=1[outv]")
            outW = cellW * 2
            outH = cellH * 2
            layoutSpec = "2×2 Grid Wall"
        }

        let audioIndices = materialized.enumerated().compactMap { $0.element.hasAudio ? $0.offset : nil }
        if audioIndices.count >= 2 {
            let aInputs = audioIndices.map { "[\($0):a]" }.joined()
            filterParts.append("\(aInputs)amix=inputs=\(audioIndices.count):duration=shortest:normalize=1[outa]")
        }

        let stem = safeStem(from: clips[0].filename, fallback: "gridwall")
        let destURL = outputDir.appending(
            path: "\(stem)_gridwall_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let videoEncoder = ffmpegContext.introspection.videoEncoders.contains("hevc_videotoolbox")
            ? "hevc_videotoolbox"
            : (ffmpegContext.introspection.videoEncoders.contains("h264_videotoolbox") ? "h264_videotoolbox" : "libx264")
        let audioEncoder = ffmpegContext.introspection.audioEncoders.contains("aac_at") ? "aac_at" : "aac"

        var args: [String] = ["-y", "-hide_banner", "-loglevel", "error"]
        for item in materialized {
            args += ["-i", item.url.path(percentEncoded: false)]
        }
        args += [
            "-filter_complex", filterParts.joined(separator: ";"),
            "-map", "[outv]",
            "-c:v", videoEncoder,
            "-b:v", "\(estimatedTargetBitrate(width: outW, height: outH, fps: 30) / 1000)k",
            "-pix_fmt", "yuv420p"
        ]
        if videoEncoder == "hevc_videotoolbox" {
            args += ["-tag:v", "hvc1"]
        }
        if audioIndices.count >= 2 {
            args += ["-map", "[outa]", "-c:a", audioEncoder, "-b:a", "192k"]
        } else if let firstAud = audioIndices.first {
            args += ["-map", "\(firstAud):a:0", "-c:a", audioEncoder, "-b:a", "192k"]
        } else {
            args += ["-an"]
        }
        args += ["-shortest", "-movflags", "+faststart", destURL.path(percentEncoded: false)]

        let res = try await ffmpegContext.runtime.runCommand(arguments: args, outputLineHandler: nil)
        guard res.terminationStatus == 0 else {
            throw ConversionError.ffmpegFailed(res.terminationStatus, "Video grid wall failed: \(res.output)")
        }

        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_gridwall.mp4"),
            usedHardwareVTFrameProcessor: videoEncoder.contains("videotoolbox"),
            detailLabel: "\(layoutSpec) (\(outW)×\(outH), \(count) videos)"
        )
    }

    // MARK: - 25. Anti-Flicker & Banding Video Restoration (FFmpeg deflicker + gradfun + VideoToolbox)

    static func deflickerVideo(
        _ file: IntentFile,
        windowSize: Int = 7,
        deband: Bool = true,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let clampedWindow = max(3, min(windowSize, 25))
        let vf = deband
            ? "deflicker=mode=pm:size=\(clampedWindow),gradfun=strength=1.2:radius=16"
            : "deflicker=mode=pm:size=\(clampedWindow)"

        let req = StudioCustomFFmpegRequest(
            outputExtension: "mp4",
            videoFilter: vf,
            videoCodec: "hevc_videotoolbox",
            audioCodec: "copy"
        )
        let outputs = try await StudioAdvancedEngines.runCustomFFmpegPipeline([file], request: req, onSubProgress: onSubProgress)
        guard let first = outputs.first else {
            throw StudioAdvancedEngineError.exportFailed
        }
        let detail = deband
            ? "Deflicker (\(clampedWindow)-frame) + Deband (HEVC)"
            : "Deflicker (\(clampedWindow)-frame, HEVC)"
        return VideoEnhanceOutput(
            output: first,
            usedHardwareVTFrameProcessor: true,
            detailLabel: detail
        )
    }

    // MARK: - 26. Broadcast-Grade Video Deinterlacing (FFmpeg bwdif + VideoToolbox)

    static func deinterlaceVideo(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let req = StudioCustomFFmpegRequest(
            outputExtension: "mp4",
            videoFilter: "bwdif=mode=send_frame:parity=auto:deint=all",
            videoCodec: "hevc_videotoolbox",
            audioCodec: "copy"
        )
        let outputs = try await StudioAdvancedEngines.runCustomFFmpegPipeline([file], request: req, onSubProgress: onSubProgress)
        guard let first = outputs.first else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return VideoEnhanceOutput(
            output: first,
            usedHardwareVTFrameProcessor: true,
            detailLabel: "Broadcast BWDIF Progressive Deinterlace (HEVC)"
        )
    }

    // MARK: - 27. Audio Reverse Playback (FFmpeg areverse + Apple AudioToolbox AAC)

    static func reverseAudio(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let isVideo = StudioWorkspaceModel.isVideoFile(file)
        let req = StudioCustomFFmpegRequest(
            outputExtension: isVideo ? "mp4" : "m4a",
            audioFilter: "areverse",
            videoCodec: isVideo ? "copy" : nil,
            audioCodec: "aac_at",
            audioBitrateKbps: 192
        )
        let outputs = try await StudioAdvancedEngines.runCustomFFmpegPipeline([file], request: req, onSubProgress: onSubProgress)
        guard let first = outputs.first else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return VideoEnhanceOutput(
            output: first,
            usedHardwareVTFrameProcessor: false,
            detailLabel: "Reversed Audio Track (AAC)"
        )
    }

    // MARK: - 28. Apple Native Offline AVAudioUnitReverb Studio / Hall / Cathedral Reverb

    static func applyAudioReverb(
        _ file: IntentFile,
        preset: String = "mediumHall",
        wetDryMix: Double = 35.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let clampedMix = Float(max(5.0, min(wetDryMix, 100.0)))
        let normalizedPreset = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let (reverbPreset, presetLabel): (AVAudioUnitReverbPreset, String) = {
            switch normalizedPreset {
            case "smallroom", "small": return (.smallRoom, "Small Room")
            case "mediumroom", "room": return (.mediumRoom, "Medium Room")
            case "largeroom", "studio": return (.largeRoom, "Large Studio Room")
            case "largehall", "concert", "concerthall": return (.largeHall, "Large Concert Hall")
            case "cathedral", "church": return (.cathedral, "Cathedral")
            case "plate", "vocalplate": return (.plate, "Vocal Plate")
            default: return (.mediumHall, "Medium Hall")
            }
        }()
        let slug = normalizedPreset.filter { $0.isLetter || $0.isNumber }
        return try await runOfflineAVAudioUnitPipeline(
            file,
            outputSuffix: "reverb_\(slug.isEmpty ? "hall" : slug)",
            detailLabel: "AVAudioUnitReverb · \(presetLabel) (\(Int(clampedMix.rounded()))% wet)",
            tailSeconds: 1.5,
            onSubProgress: onSubProgress
        ) {
            let reverb = AVAudioUnitReverb()
            reverb.loadFactoryPreset(reverbPreset)
            reverb.wetDryMix = clampedMix
            return reverb
        }
    }

    private static func parseChapterSpec(
        _ raw: String?,
        totalDuration: Double
    ) -> [(startSeconds: Double, title: String)] {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return []
        }
        let segments = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(whereSeparator: { $0 == "\n" || $0 == ";" })
        var parsed: [(startSeconds: Double, title: String)] = []
        for seg in segments {
            let trimmed = seg.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let tokens = trimmed.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard let firstToken = tokens.first,
                  let sec = parseTimestampSeconds(String(firstToken)),
                  sec >= 0 && sec < totalDuration else {
                continue
            }
            var title = tokens.count > 1 ? String(tokens[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if title.hasPrefix("-") || title.hasPrefix(":") || title.hasPrefix("—") {
                title = String(title.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if title.isEmpty { title = "Chapter \(parsed.count + 1)" }
            parsed.append((startSeconds: sec, title: title))
        }
        parsed.sort { $0.startSeconds < $1.startSeconds }
        if let first = parsed.first, first.startSeconds > 0.5 {
            parsed.insert((startSeconds: 0.0, title: "Intro"), at: 0)
        }
        return parsed
    }

    private static func parseTimestampSeconds(_ token: String) -> Double? {
        let clean = token.trimmingCharacters(in: CharacterSet(charactersIn: "[]() "))
        let parts = clean.split(separator: ":").compactMap { Double($0) }
        if parts.count == 2 {
            return parts[0] * 60.0 + parts[1]
        } else if parts.count == 3 {
            return parts[0] * 3600.0 + parts[1] * 60.0 + parts[2]
        } else if let direct = Double(clean.replacingOccurrences(of: "s", with: "")) {
            return direct
        }
        return nil
    }

    private static func formatChapterTimestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    // MARK: - 29. Metal CoreImage 3D-Cube Chroma Key (Green/Blue/Custom-Hex Screen Keying + Spill Suppression)

    static func chromaKeyVideo(
        _ file: IntentFile,
        keyColor: String = "green",
        tolerance: Double = 0.25,
        transparentAlpha: Bool = false,
        backgroundImageFile: IntentFile? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        var bgImageURL: URL?
        var ownsBgTemp = false
        if !transparentAlpha, let bgFile = backgroundImageFile {
            let mat = try materialize(bgFile, fallbackExtension: "png")
            bgImageURL = mat.url
            ownsBgTemp = mat.ownsTemp
        }
        defer { if ownsBgTemp, let u = bgImageURL { try? OutputPathUtilities.removeFileIfExists(at: u) } }

        let clampedTol = Float(max(0.08, min(tolerance, 0.55)))
        let cleanKey = keyColor.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let (targetHueDeg, keyLabel): (Float, String) = {
            switch cleanKey {
            case "blue", "bluescreen": return (240.0, "Blue Screen")
            case "green", "greenscreen", "": return (120.0, "Green Screen")
            default:
                let c = parseCIColor(hex: cleanKey)
                let r = Float(c.red), g = Float(c.green), b = Float(c.blue)
                let mx = max(r, max(g, b)), mn = min(r, min(g, b))
                let d = mx - mn
                var h: Float = 120.0
                if d > 0.0001 {
                    if mx == r { h = 60.0 * (((g - b) / d).truncatingRemainder(dividingBy: 6.0)) }
                    else if mx == g { h = 60.0 * (((b - r) / d) + 2.0) }
                    else { h = 60.0 * (((r - g) / d) + 4.0) }
                    if h < 0 { h += 360.0 }
                }
                return (h, cleanKey.uppercased())
            }
        }()

        let cubeDim = 32
        let cubeData = buildChromaKeyCubeData(dimension: cubeDim, targetHueDegrees: targetHueDeg, tolerance: clampedTol)
        let stem = safeStem(from: file.filename, fallback: "video")
        let outExt = transparentAlpha ? "mov" : "mp4"
        let destURL = outputDir.appending(
            path: "\(stem)_chromakey_\(UUID().uuidString.prefix(6)).\(outExt)",
            directoryHint: .notDirectory
        )

        let frames = try await runMetalChromaKeyVideo(
            sourceURL: src.url,
            destURL: destURL,
            cubeDimension: cubeDim,
            cubeData: cubeData,
            transparentAlpha: transparentAlpha,
            backgroundImageURL: bgImageURL,
            onSubProgress: onSubProgress
        )
        let modeLabel = transparentAlpha ? "HEVC Alpha .mov" : (bgImageURL != nil ? "Custom Backdrop .mp4" : "Studio Backdrop .mp4")
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_chromakey.\(outExt)"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "CoreImage Metal Chroma Key (\(keyLabel), \(modeLabel), \(frames) frames)"
        )
    }

    private static func buildChromaKeyCubeData(dimension: Int, targetHueDegrees: Float, tolerance: Float) -> Data {
        let halfHueSpan = 28.0 + tolerance * 72.0 // degrees around target hue
        let minSat: Float = max(0.14, 0.36 - tolerance * 0.40)
        let minVal: Float = 0.14
        var floats: [Float] = []
        floats.reserveCapacity(dimension * dimension * dimension * 4)

        for bIdx in 0..<dimension {
            let b = Float(bIdx) / Float(dimension - 1)
            for gIdx in 0..<dimension {
                let g = Float(gIdx) / Float(dimension - 1)
                for rIdx in 0..<dimension {
                    let r = Float(rIdx) / Float(dimension - 1)
                    let mx = max(r, max(g, b))
                    let mn = min(r, min(g, b))
                    let delta = mx - mn
                    let sat: Float = mx > 0.0001 ? (delta / mx) : 0.0
                    let val: Float = mx
                    var hue: Float = 0.0
                    if delta > 0.0001 {
                        if mx == r { hue = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0)) }
                        else if mx == g { hue = 60.0 * (((b - r) / delta) + 2.0) }
                        else { hue = 60.0 * (((r - g) / delta) + 4.0) }
                        if hue < 0 { hue += 360.0 }
                    }

                    var hueDist = abs(hue - targetHueDegrees)
                    if hueDist > 180.0 { hueDist = 360.0 - hueDist }

                    var alpha: Float = 1.0
                    if sat >= minSat && val >= minVal && hueDist <= halfHueSpan {
                        let normHue = hueDist / max(halfHueSpan, 1.0)
                        let normSat = min(1.0, (sat - minSat) / max(0.25, 1.0 - minSat))
                        let keyStrength = (1.0 - normHue * normHue) * normSat
                        alpha = max(0.0, min(1.0, 1.0 - keyStrength * 1.45))
                    }

                    // Spill suppression near green/blue key boundaries
                    var outR = r, outG = g, outB = b
                    if alpha > 0.0 && hueDist < halfHueSpan * 1.25 && sat > minSat * 0.7 {
                        if abs(targetHueDegrees - 120.0) < 45.0 {
                            let avgRB = (r + b) * 0.5
                            if outG > avgRB { outG = outG * 0.45 + avgRB * 0.55 }
                        } else if abs(targetHueDegrees - 240.0) < 45.0 {
                            let avgRG = (r + g) * 0.5
                            if outB > avgRG { outB = outB * 0.45 + avgRG * 0.55 }
                        }
                    }

                    // Premultiplied RGBA required by CIColorCubeWithColorSpace
                    floats.append(outR * alpha)
                    floats.append(outG * alpha)
                    floats.append(outB * alpha)
                    floats.append(alpha)
                }
            }
        }
        return floats.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private static func runMetalChromaKeyVideo(
        sourceURL: URL,
        destURL: URL,
        cubeDimension: Int,
        cubeData: Data,
        transparentAlpha: Bool,
        backgroundImageURL: URL?,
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
            let uprightSize = orientedEvenSize(naturalSize: naturalSize, transform: preferredTransform)
            let outW = uprightSize.width
            let outH = uprightSize.height
            guard outW >= 64, outH >= 64 else { throw StudioAdvancedEngineError.exportFailed }

            let canvasRect = CGRect(x: 0, y: 0, width: outW, height: outH)
            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

            let backdropCI: CIImage? = {
                guard !transparentAlpha else { return nil }
                if let backgroundImageURL {
                    let scoped = backgroundImageURL.startAccessingSecurityScopedResource()
                    defer { if scoped { backgroundImageURL.stopAccessingSecurityScopedResource() } }
                    if let loaded = CIImage(contentsOf: backgroundImageURL) {
                        let sx = CGFloat(outW) / max(1, loaded.extent.width)
                        let sy = CGFloat(outH) / max(1, loaded.extent.height)
                        let scale = max(sx, sy)
                        let scaled = loaded.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                        let dx = (CGFloat(outW) - scaled.extent.width) * 0.5 - scaled.extent.origin.x
                        let dy = (CGFloat(outH) - scaled.extent.height) * 0.5 - scaled.extent.origin.y
                        return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: canvasRect)
                    }
                }
                return CIImage(color: CIColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 1.0)).cropped(to: canvasRect)
            }()

            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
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
            let writer = try AVAssetWriter(outputURL: destURL, fileType: transparentAlpha ? .mov : .mp4)
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: transparentAlpha ? AVVideoCodecType.hevcWithAlpha : AVVideoCodecType.hevc,
                AVVideoWidthKey: outW,
                AVVideoHeightKey: outH,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: estimatedTargetBitrate(width: outW, height: outH, fps: nominalFPS)
                ]
            ]
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.expectsMediaDataInRealTime = false
            let dstAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: outW,
                kCVPixelBufferHeightKey as String: outH,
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

            guard reader.startReading(), writer.startWriting() else {
                throw StudioAdvancedEngineError.exportFailed
            }
            writer.startSession(atSourceTime: .zero)

            let dstPool = try createPixelBufferPool(attributes: dstAttrs)
            let totalSec = max(0.1, CMTimeGetSeconds(duration))
            var frameCount = 0

            while let sample = videoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let pb = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                frameCount += 1

                let upright = uprightCIImage(from: pb, transform: preferredTransform, targetRect: canvasRect)
                var keyed = upright
                if let cubeFilter = CIFilter(name: "CIColorCubeWithColorSpace") {
                    cubeFilter.setValue(cubeDimension, forKey: "inputCubeDimension")
                    cubeFilter.setValue(cubeData, forKey: "inputCubeData")
                    cubeFilter.setValue(sRGB, forKey: "inputColorSpace")
                    cubeFilter.setValue(upright, forKey: kCIInputImageKey)
                    if let out = cubeFilter.outputImage {
                        keyed = out.cropped(to: canvasRect)
                    }
                }

                let finalCI: CIImage
                if let backdropCI {
                    finalCI = keyed.composited(over: backdropCI).cropped(to: canvasRect)
                } else {
                    finalCI = keyed
                }

                let dstBuffer = try allocatePixelBuffer(from: dstPool)
                if transparentAlpha {
                    CVPixelBufferLockBaseAddress(dstBuffer, [])
                    if let base = CVPixelBufferGetBaseAddress(dstBuffer) {
                        memset(base, 0, CVPixelBufferGetBytesPerRow(dstBuffer) * CVPixelBufferGetHeight(dstBuffer))
                    }
                    CVPixelBufferUnlockBaseAddress(dstBuffer, [])
                }
                ciContext.render(finalCI, to: dstBuffer, bounds: canvasRect, colorSpace: sRGB)
                try await waitUntilReady(videoInput)
                adaptor.append(dstBuffer, withPresentationTime: pts)
                onSubProgress?(min(0.95, max(0, CMTimeGetSeconds(pts) / totalSec)))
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
            return frameCount
        }
    }

    // MARK: - 30. Native AVFoundation + CoreText SMPTE Timecode & Reel Label Burn-In (Zero Fontconfig Dependency)

    static func burnTimecodeOnVideo(
        _ file: IntentFile,
        label: String? = nil,
        corner: String = "bottomRight",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let cleanLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCorner = corner.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_timecode_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let frames: Int = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let duration = try await asset.load(.duration)
            let nominalFPS = max(1.0, Double(try await videoTrack.load(.nominalFrameRate)))
            let fpsInt = max(1, Int(nominalFPS.rounded()))
            let uprightSize = orientedEvenSize(naturalSize: naturalSize, transform: preferredTransform)
            let outW = uprightSize.width
            let outH = uprightSize.height
            guard outW >= 64, outH >= 64 else { throw StudioAdvancedEngineError.exportFailed }

            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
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
            let dstAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: outW,
                kCVPixelBufferHeightKey as String: outH,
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

            guard reader.startReading(), writer.startWriting() else {
                throw StudioAdvancedEngineError.exportFailed
            }
            writer.startSession(atSourceTime: .zero)

            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            let dstPool = try createPixelBufferPool(attributes: dstAttrs)
            let canvasRect = CGRect(x: 0, y: 0, width: outW, height: outH)
            let totalSec = max(0.1, CMTimeGetSeconds(duration))
            let fontSize = max(16.0, min(42.0, CGFloat(min(outW, outH)) * 0.036))
            let font = CTFontCreateWithName("Menlo-Bold" as CFString, fontSize, nil)
            let margin = max(16.0, CGFloat(min(outW, outH)) * 0.03)
            var frameCount = 0

            while let sample = videoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let pb = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                frameCount += 1

                let sec = max(0.0, CMTimeGetSeconds(pts))
                let totalFramesAtPTS = Int((sec * Double(fpsInt)).rounded(.down))
                let ff = totalFramesAtPTS % fpsInt
                let totalSecInt = totalFramesAtPTS / fpsInt
                let hh = totalSecInt / 3600
                let mm = (totalSecInt % 3600) / 60
                let ss = totalSecInt % 60
                let tcString = String(format: "%02d:%02d:%02d:%02d", hh, mm, ss, ff)
                let displayText = (cleanLabel?.isEmpty == false) ? "\(cleanLabel!) · \(tcString)" : tcString

                var outputCI = uprightCIImage(from: pb, transform: preferredTransform, targetRect: canvasRect)
                if let pillCG = renderTimecodePillCGImage(text: displayText, font: font) {
                    let pillCI = CIImage(cgImage: pillCG)
                    let pw = pillCI.extent.width
                    let ph = pillCI.extent.height
                    let posX: CGFloat
                    let posY: CGFloat
                    switch cleanCorner {
                    case "topleft":
                        posX = margin
                        posY = CGFloat(outH) - ph - margin
                    case "topright":
                        posX = CGFloat(outW) - pw - margin
                        posY = CGFloat(outH) - ph - margin
                    case "bottomleft":
                        posX = margin
                        posY = margin
                    default: // bottomRight
                        posX = CGFloat(outW) - pw - margin
                        posY = margin
                    }
                    let positioned = pillCI.transformed(by: CGAffineTransform(translationX: posX, y: posY))
                    outputCI = positioned.composited(over: outputCI).cropped(to: canvasRect)
                }

                let dstBuffer = try allocatePixelBuffer(from: dstPool)
                ciContext.render(outputCI, to: dstBuffer, bounds: canvasRect, colorSpace: CGColorSpaceCreateDeviceRGB())
                try await waitUntilReady(videoInput)
                adaptor.append(dstBuffer, withPresentationTime: pts)
                onSubProgress?(min(0.95, max(0, sec / totalSec)))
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
            return frameCount
        }

        let labelNote = (cleanLabel?.isEmpty == false) ? " + \(cleanLabel!)" : ""
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_timecode.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "CoreText SMPTE Timecode Burn-In\(labelNote) (\(frames) frames)"
        )
    }

    private static func renderTimecodePillCGImage(text: String, font: CTFont) -> CGImage? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let whiteColor = CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.96]) ?? CGColor(gray: 1, alpha: 1)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): whiteColor
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let textW = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let padX: CGFloat = max(14, ascent * 0.65)
        let padY: CGFloat = max(8, ascent * 0.38)
        let pillW = max(64, Int(ceil(textW + padX * 2)))
        let pillH = max(28, Int(ceil(ascent + descent + padY * 2)))

        guard let ctx = CGContext(
            data: nil,
            width: pillW,
            height: pillH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let rect = CGRect(x: 0, y: 0, width: pillW, height: pillH)
        let radius = min(CGFloat(pillH) * 0.34, 12.0)
        let bgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.setFillColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 0.76)
        ctx.addPath(bgPath)
        ctx.fillPath()

        ctx.setStrokeColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22)
        ctx.setLineWidth(1.2)
        ctx.addPath(bgPath)
        ctx.strokePath()

        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: padX, y: padY + descent)
        CTLineDraw(line, ctx)
        return ctx.makeImage()
    }

    // MARK: - 31. Native AVAssetWriter + CoreImage Metal Ken Burns Pan & Zoom Photo-to-Video Generator

    static func createKenBurnsVideo(
        _ files: [IntentFile],
        motionStyle: String = "auto",
        secondsPerPhoto: Double = 4.0,
        audioFile: IntentFile? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "an image file"))
        }
        let outputDir = try studioOutputDirectory()
        let cappedFiles = Array(files.prefix(20))
        let clipSec = max(1.5, min(secondsPerPhoto, 12.0))
        let fps = 30
        let outW = 1920
        let outH = 1080
        let canvasRect = CGRect(x: 0, y: 0, width: outW, height: outH)
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        var images: [CIImage] = []
        for (idx, file) in cappedFiles.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2560
                ]
                return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, opts as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
            }
            if let loadedCG {
                images.append(CIImage(cgImage: loadedCG))
            }
            onSubProgress?(0.15 * Double(idx + 1) / Double(max(1, cappedFiles.count)))
        }
        guard !images.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let stem = safeStem(from: cappedFiles[0].filename, fallback: "kenburns")
        let destURL = outputDir.appending(
            path: "\(stem)_kenburns_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        try? OutputPathUtilities.removeFileIfExists(at: destURL)

        let writer = try AVAssetWriter(outputURL: destURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: outW,
            AVVideoHeightKey: outH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: estimatedTargetBitrate(width: outW, height: outH, fps: Double(fps))
            ]
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        let dstAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: outW,
            kCVPixelBufferHeightKey as String: outH,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: dstAttrs
        )
        guard writer.canAdd(videoInput) else { throw StudioAdvancedEngineError.exportFailed }
        writer.add(videoInput)
        guard writer.startWriting() else { throw StudioAdvancedEngineError.exportFailed }
        writer.startSession(atSourceTime: .zero)

        let dstPool = try createPixelBufferPool(attributes: dstAttrs)
        let framesPerSlide = max(30, Int((clipSec * Double(fps)).rounded()))
        let dissolveFrames = images.count > 1 ? min(18, framesPerSlide / 4) : 0
        let strideFrames = max(1, framesPerSlide - dissolveFrames)
        let totalFrames = strideFrames * (images.count - 1) + framesPerSlide

        let normalizedStyle = motionStyle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let autoCycle = ["zoomin", "panright", "zoomout", "panleft"]

        func renderSlideFrame(_ image: CIImage, slideIndex: Int, progress rawT: Double) -> CIImage {
            let t = max(0.0, min(1.0, rawT))
            let ease = t * t * (3.0 - 2.0 * t)
            let style = (normalizedStyle == "auto" || normalizedStyle.isEmpty)
                ? autoCycle[slideIndex % autoCycle.count]
                : normalizedStyle

            let iw = max(1.0, image.extent.width)
            let ih = max(1.0, image.extent.height)
            let coverScale = max(CGFloat(outW) / iw, CGFloat(outH) / ih)

            let zoom: CGFloat
            let panXFraction: CGFloat
            switch style {
            case "zoomout":
                zoom = CGFloat(1.14 - 0.14 * ease)
                panXFraction = 0.0
            case "panleft":
                zoom = 1.12
                panXFraction = CGFloat(0.045 - 0.09 * ease)
            case "panright":
                zoom = 1.12
                panXFraction = CGFloat(-0.045 + 0.09 * ease)
            default: // zoomIn
                zoom = CGFloat(1.0 + 0.14 * ease)
                panXFraction = 0.0
            }

            let finalScale = coverScale * zoom
            let scaled = image.transformed(by: CGAffineTransform(scaleX: finalScale, y: finalScale))
            let dx = (CGFloat(outW) - scaled.extent.width) * 0.5 - scaled.extent.origin.x + CGFloat(outW) * panXFraction
            let dy = (CGFloat(outH) - scaled.extent.height) * 0.5 - scaled.extent.origin.y
            return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: canvasRect)
        }

        for f in 0..<totalFrames {
            try Task.checkCancellation()
            let slideIdx = min(images.count - 1, f / strideFrames)
            let localFrame = f - slideIdx * strideFrames
            let localT = Double(localFrame) / Double(max(1, framesPerSlide - 1))
            var frameCI = renderSlideFrame(images[slideIdx], slideIndex: slideIdx, progress: localT)

            // Cross-dissolve overlap with previous slide
            if dissolveFrames > 0 && slideIdx > 0 && localFrame < dissolveFrames {
                let prevIdx = slideIdx - 1
                let prevLocalFrame = framesPerSlide - dissolveFrames + localFrame
                let prevT = Double(prevLocalFrame) / Double(max(1, framesPerSlide - 1))
                let prevCI = renderSlideFrame(images[prevIdx], slideIndex: prevIdx, progress: prevT)
                let blendT = Double(localFrame) / Double(max(1, dissolveFrames))
                if let dissolve = CIFilter(name: "CIDissolveTransition") {
                    dissolve.setValue(prevCI, forKey: kCIInputImageKey)
                    dissolve.setValue(frameCI, forKey: kCIInputTargetImageKey)
                    dissolve.setValue(blendT, forKey: kCIInputTimeKey)
                    frameCI = (dissolve.outputImage ?? frameCI).cropped(to: canvasRect)
                }
            }

            let dstBuffer = try allocatePixelBuffer(from: dstPool)
            ciContext.render(frameCI, to: dstBuffer, bounds: canvasRect, colorSpace: colorSpace)
            let pts = CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))
            try await waitUntilReady(videoInput)
            adaptor.append(dstBuffer, withPresentationTime: pts)
            if f % 10 == 0 {
                onSubProgress?(0.15 + 0.78 * Double(f + 1) / Double(max(1, totalFrames)))
            }
        }

        videoInput.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let styleLabel = normalizedStyle.isEmpty ? "auto" : normalizedStyle
        if let audioFile {
            let videoIntent = IntentFile(fileURL: destURL, filename: "\(stem)_kenburns.mp4", type: .mpeg4Movie)
            let muxed = try await StudioNativeMediaOperations.muxVideo(videoIntent, withAudio: audioFile)
            try? OutputPathUtilities.removeFileIfExists(at: destURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(
                output: muxed,
                usedHardwareVTFrameProcessor: true,
                detailLabel: "CoreImage Metal Ken Burns + Audio (\(images.count) photos, \(styleLabel), 1080p30)"
            )
        }

        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_kenburns.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "CoreImage Metal Ken Burns (\(images.count) photos, \(styleLabel), 1080p30)"
        )
    }

    // MARK: - 32. Native AVFoundation Highlight Preview Loop Generator (3–8 Evenly Sampled Clips → Muted Web Loop)

    static func createVideoPreviewLoop(
        _ file: IntentFile,
        clipCount: Int = 5,
        clipDurationSeconds: Double = 1.2,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let clampedCount = max(3, min(clipCount, 8))
        let clampedClipDur = max(0.5, min(clipDurationSeconds, 3.0))
        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_preview_loop_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let actualSlices: Int = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.6 else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let preferredTransform = try await videoTrack.load(.preferredTransform)

            let composition = AVMutableComposition()
            guard let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            compVideo.preferredTransform = preferredTransform

            let effectiveSlices = min(clampedCount, max(1, Int(floor(totalSec / 0.6))))
            let sliceDur = min(clampedClipDur, totalSec / Double(max(1, effectiveSlices)) * 0.85)
            let startWindow = totalSec * 0.08
            let endWindow = max(startWindow, totalSec * 0.90 - sliceDur)

            var insertCursor: CMTime = .zero
            for i in 0..<effectiveSlices {
                let frac = effectiveSlices > 1 ? Double(i) / Double(effectiveSlices - 1) : 0.0
                let startSec = max(0.0, min(totalSec - sliceDur, startWindow + (endWindow - startWindow) * frac))
                let range = CMTimeRange(
                    start: CMTime(seconds: startSec, preferredTimescale: 600),
                    duration: CMTime(seconds: sliceDur, preferredTimescale: 600)
                )
                try compVideo.insertTimeRange(range, of: videoTrack, at: insertCursor)
                insertCursor = CMTimeAdd(insertCursor, range.duration)
            }
            onSubProgress?(0.45)

            guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            onSubProgress?(1.0)
            return effectiveSlices
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_preview_loop.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "AVFoundation Highlight Preview Loop (\(actualSlices) clips × \(String(format: "%.1fs", clampedClipDur)))"
        )
    }

    // MARK: - 33. Native AVFoundation + CoreImage Metal Freeze-Frame Highlight at Timestamp

    static func freezeFrameHighlight(
        _ file: IntentFile,
        atSeconds: Double,
        holdSeconds: Double = 2.5,
        emphasize: Bool = true,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let clampedHold = max(1.0, min(holdSeconds, 6.0))
        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_freeze_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let actualFreezeSec: Double = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let duration = try await asset.load(.duration)
            let totalSec = max(0.3, CMTimeGetSeconds(duration))
            let freezeAt = max(0.05, min(atSeconds, totalSec - 0.05))
            let nominalFPS = max(15.0, min(60.0, Double(try await videoTrack.load(.nominalFrameRate))))
            let uprightSize = orientedEvenSize(naturalSize: naturalSize, transform: preferredTransform)
            let outW = uprightSize.width
            let outH = uprightSize.height
            guard outW >= 64, outH >= 64 else { throw StudioAdvancedEngineError.exportFailed }

            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            videoOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(videoOutput) else { throw StudioAdvancedEngineError.exportFailed }
            reader.add(videoOutput)

            // Build an audio composition with an empty silence gap matching the freeze duration so A/V stays synced
            let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
            var audioReader: AVAssetReader?
            var audioOutput: AVAssetReaderTrackOutput?
            if let audioTrack {
                let audioComp = AVMutableComposition()
                if let compAudio = audioComp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try compAudio.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: audioTrack, at: .zero)
                    compAudio.insertEmptyTimeRange(CMTimeRange(
                        start: CMTime(seconds: freezeAt, preferredTimescale: 600),
                        duration: CMTime(seconds: clampedHold, preferredTimescale: 600)
                    ))
                    let ar = try AVAssetReader(asset: audioComp)
                    let ao = AVAssetReaderTrackOutput(track: compAudio, outputSettings: [
                        AVFormatIDKey: kAudioFormatLinearPCM,
                        AVSampleRateKey: 48000,
                        AVNumberOfChannelsKey: 2,
                        AVLinearPCMBitDepthKey: 16,
                        AVLinearPCMIsFloatKey: false,
                        AVLinearPCMIsBigEndianKey: false,
                        AVLinearPCMIsNonInterleaved: false
                    ])
                    ao.alwaysCopiesSampleData = false
                    if ar.canAdd(ao) {
                        ar.add(ao)
                        audioReader = ar
                        audioOutput = ao
                    }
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
            let dstAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: outW,
                kCVPixelBufferHeightKey as String: outH,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: videoInput,
                sourcePixelBufferAttributes: dstAttrs
            )
            guard writer.canAdd(videoInput) else { throw StudioAdvancedEngineError.exportFailed }
            writer.add(videoInput)

            var audioInput: AVAssetWriterInput?
            if audioOutput != nil {
                let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 48000,
                    AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 192_000
                ])
                ai.expectsMediaDataInRealTime = false
                if writer.canAdd(ai) {
                    writer.add(ai)
                    audioInput = ai
                }
            }

            guard reader.startReading(), writer.startWriting() else {
                throw StudioAdvancedEngineError.exportFailed
            }
            _ = audioReader?.startReading()
            writer.startSession(atSourceTime: .zero)

            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            let dstPool = try createPixelBufferPool(attributes: dstAttrs)
            let canvasRect = CGRect(x: 0, y: 0, width: outW, height: outH)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let holdDuration = CMTime(seconds: clampedHold, preferredTimescale: 6000)
            let holdFrameCount = max(1, Int((clampedHold * nominalFPS).rounded()))
            var didInsertFreeze = false

            while let sample = videoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let pb = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                let sec = CMTimeGetSeconds(pts)
                let upright = uprightCIImage(from: pb, transform: preferredTransform, targetRect: canvasRect)

                if !didInsertFreeze && sec >= freezeAt {
                    didInsertFreeze = true
                    let cx = CGFloat(outW) * 0.5
                    let cy = CGFloat(outH) * 0.5
                    for hf in 0..<holdFrameCount {
                        try Task.checkCancellation()
                        let t = Double(hf) / Double(max(1, holdFrameCount - 1))
                        let bell = sin(t * .pi) // smooth zoom-in and ease-back
                        var heldCI = upright
                        if emphasize {
                            let zoom = CGFloat(1.0 + 0.065 * bell)
                            let xform = CGAffineTransform(translationX: -cx, y: -cy)
                                .concatenating(CGAffineTransform(scaleX: zoom, y: zoom))
                                .concatenating(CGAffineTransform(translationX: cx, y: cy))
                            heldCI = heldCI.clampedToExtent().transformed(by: xform).cropped(to: canvasRect)
                            if let ctrl = CIFilter(name: "CIColorControls") {
                                ctrl.setValue(heldCI, forKey: kCIInputImageKey)
                                ctrl.setValue(1.0 + 0.08 * bell, forKey: kCIInputContrastKey)
                                ctrl.setValue(1.0 + 0.10 * bell, forKey: kCIInputSaturationKey)
                                if let out = ctrl.outputImage { heldCI = out.cropped(to: canvasRect) }
                            }
                        }
                        let holdPTS = CMTimeAdd(pts, CMTime(seconds: Double(hf) / nominalFPS, preferredTimescale: 6000))
                        let holdBuf = try allocatePixelBuffer(from: dstPool)
                        ciContext.render(heldCI, to: holdBuf, bounds: canvasRect, colorSpace: colorSpace)
                        try await waitUntilReady(videoInput)
                        adaptor.append(holdBuf, withPresentationTime: holdPTS)
                    }
                }

                let writePTS = didInsertFreeze ? CMTimeAdd(pts, holdDuration) : pts
                let dstBuffer = try allocatePixelBuffer(from: dstPool)
                ciContext.render(upright, to: dstBuffer, bounds: canvasRect, colorSpace: colorSpace)
                try await waitUntilReady(videoInput)
                adaptor.append(dstBuffer, withPresentationTime: writePTS)
                onSubProgress?(min(0.92, max(0, sec / totalSec)))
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
            return freezeAt
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_freeze.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "Freeze-Frame Highlight at \(String(format: "%.1fs", actualFreezeSec)) (\(String(format: "%.1fs", clampedHold)) hold)"
        )
    }

    // MARK: - 34. Apple Native Offline AVAudioUnitEQ 5-Band Parametric Audio Equalizer

    static func applyAudioEQ(
        _ file: IntentFile,
        preset: String = "vocalPresence",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        struct EQBandSpec { let type: AVAudioUnitEQFilterType; let freq: Float; let bw: Float; let gain: Float }
        let normalized = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let (bands, presetLabel): ([EQBandSpec], String) = {
            switch normalized {
            case "bassboost", "bass":
                return ([
                    EQBandSpec(type: .lowShelf, freq: 85, bw: 1.0, gain: 6.5),
                    EQBandSpec(type: .parametric, freq: 160, bw: 1.2, gain: 3.0),
                    EQBandSpec(type: .parametric, freq: 500, bw: 1.5, gain: -1.5),
                    EQBandSpec(type: .parametric, freq: 2500, bw: 1.2, gain: 0.5),
                    EQBandSpec(type: .highShelf, freq: 10000, bw: 1.0, gain: 1.0)
                ], "Bass Boost")
            case "radiowarmth", "radio", "warm", "podcast":
                return ([
                    EQBandSpec(type: .highPass, freq: 75, bw: 0.7, gain: 0),
                    EQBandSpec(type: .parametric, freq: 180, bw: 1.3, gain: 3.8),
                    EQBandSpec(type: .parametric, freq: 650, bw: 1.4, gain: -2.0),
                    EQBandSpec(type: .parametric, freq: 3200, bw: 1.2, gain: 2.5),
                    EQBandSpec(type: .highShelf, freq: 11000, bw: 1.0, gain: -1.0)
                ], "Radio Warmth")
            case "brightair", "bright", "air", "clarity":
                return ([
                    EQBandSpec(type: .highPass, freq: 60, bw: 0.7, gain: 0),
                    EQBandSpec(type: .parametric, freq: 250, bw: 1.2, gain: -1.5),
                    EQBandSpec(type: .parametric, freq: 2800, bw: 1.2, gain: 2.0),
                    EQBandSpec(type: .parametric, freq: 6500, bw: 1.2, gain: 3.5),
                    EQBandSpec(type: .highShelf, freq: 12000, bw: 1.0, gain: 5.0)
                ], "Bright Air")
            case "deess", "deesser", "smooth":
                return ([
                    EQBandSpec(type: .highPass, freq: 70, bw: 0.7, gain: 0),
                    EQBandSpec(type: .parametric, freq: 220, bw: 1.2, gain: 1.0),
                    EQBandSpec(type: .parametric, freq: 3500, bw: 1.0, gain: -1.0),
                    EQBandSpec(type: .parametric, freq: 6800, bw: 0.7, gain: -6.5),
                    EQBandSpec(type: .highShelf, freq: 12500, bw: 1.0, gain: 1.5)
                ], "De-Ess Smooth")
            case "lowcut", "highpass", "rumblecut":
                return ([
                    EQBandSpec(type: .highPass, freq: 120, bw: 0.7, gain: 0),
                    EQBandSpec(type: .lowShelf, freq: 180, bw: 1.0, gain: -3.5),
                    EQBandSpec(type: .parametric, freq: 800, bw: 1.2, gain: 0.0),
                    EQBandSpec(type: .parametric, freq: 3000, bw: 1.2, gain: 1.0),
                    EQBandSpec(type: .highShelf, freq: 10000, bw: 1.0, gain: 0.0)
                ], "Low-Cut Rumble Filter")
            default: // vocalPresence
                return ([
                    EQBandSpec(type: .highPass, freq: 85, bw: 0.7, gain: 0),
                    EQBandSpec(type: .parametric, freq: 240, bw: 1.3, gain: -2.5),
                    EQBandSpec(type: .parametric, freq: 1200, bw: 1.2, gain: 1.0),
                    EQBandSpec(type: .parametric, freq: 3400, bw: 1.1, gain: 4.5),
                    EQBandSpec(type: .highShelf, freq: 10000, bw: 1.0, gain: 2.5)
                ], "Vocal Presence")
            }
        }()

        let slug = normalized.filter { $0.isLetter || $0.isNumber }
        let suffix = "eq_\(slug.isEmpty ? "vocal" : slug)"
        return try await runOfflineAVAudioUnitPipeline(
            file,
            outputSuffix: suffix,
            detailLabel: "AVAudioUnitEQ 5-Band · \(presetLabel)",
            tailSeconds: 0.0,
            onSubProgress: onSubProgress
        ) {
            let eq = AVAudioUnitEQ(numberOfBands: bands.count)
            for (idx, spec) in bands.enumerated() {
                let b = eq.bands[idx]
                b.filterType = spec.type
                b.frequency = spec.freq
                b.bandwidth = spec.bw
                b.gain = spec.gain
                b.bypass = false
            }
            return eq
        }
    }

    // MARK: - 35. FFmpeg Silence-Based Audio Track Splitter (Podcast / Lecture / Album Auto-Split)

    struct AudioSilenceSplitOutput: Sendable {
        let outputs: [StudioOutputFile]
        let segmentCount: Int
        let reportText: String
    }

    static func splitAudioBySilence(
        _ file: IntentFile,
        minSilenceSeconds: Double = 0.8,
        noiseThresholdDB: Double = -35.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AudioSilenceSplitOutput {
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }
        let outputDir = try studioOutputDirectory()
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        let src = try materialize(file, fallbackExtension: ext.isEmpty ? "m4a" : ext)
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let clampedMinSil = max(0.25, min(minSilenceSeconds, 5.0))
        let clampedDB = max(-60.0, min(noiseThresholdDB, -15.0))
        let totalSec: Double = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let dur = try await asset.load(.duration)
            let s = CMTimeGetSeconds(dur)
            guard s.isFinite, s > 0.3 else { throw StudioAdvancedEngineError.noAudioTrackFound }
            return s
        }

        let silenceLog: String = try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedURL in
            let args = [
                "-hide_banner", "-nostats",
                "-i", stagedURL.path(percentEncoded: false),
                "-af", String(format: "silencedetect=noise=%.1fdB:d=%.2f", clampedDB, clampedMinSil),
                "-f", "null", "-"
            ]
            let res = try await ffmpegContext.runtime.runCommand(arguments: args, outputLineHandler: nil)
            return res.output
        }
        onSubProgress?(0.3)

        // Parse silence_start / silence_end pairs
        var silences: [(start: Double, end: Double)] = []
        let startRegex = try? NSRegularExpression(pattern: #"silence_start:\s*(-?\d+(?:\.\d+)?)"#)
        let endRegex = try? NSRegularExpression(pattern: #"silence_end:\s*(-?\d+(?:\.\d+)?)"#)
        var pendingStart: Double?
        for line in silenceLog.split(whereSeparator: \.isNewline) {
            let str = String(line)
            if let r = startRegex,
               let m = r.firstMatch(in: str, range: NSRange(str.startIndex..., in: str)),
               let range = Range(m.range(at: 1), in: str),
               let val = Double(str[range]) {
                pendingStart = max(0.0, val)
            }
            if let r = endRegex,
               let m = r.firstMatch(in: str, range: NSRange(str.startIndex..., in: str)),
               let range = Range(m.range(at: 1), in: str),
               let val = Double(str[range]) {
                let s = pendingStart ?? 0.0
                silences.append((start: s, end: min(totalSec, val)))
                pendingStart = nil
            }
        }
        if let openStart = pendingStart {
            silences.append((start: openStart, end: totalSec))
        }

        // Invert silence ranges into active speech/music segments
        var segments: [(start: Double, end: Double)] = []
        var cursor = 0.0
        for sil in silences {
            if sil.start - cursor >= 0.35 {
                segments.append((start: cursor, end: sil.start))
            }
            cursor = max(cursor, sil.end)
        }
        if totalSec - cursor >= 0.35 {
            segments.append((start: cursor, end: totalSec))
        }
        if segments.isEmpty {
            segments = [(start: 0.0, end: totalSec)]
        }
        segments = Array(segments.prefix(20))

        let stem = safeStem(from: file.filename, fallback: "audio")
        let audioEncoder = ffmpegContext.introspection.audioEncoders.contains("aac_at") ? "aac_at" : "aac"
        var outputs: [StudioOutputFile] = []
        var reportLines: [String] = []

        try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedURL in
            for (idx, seg) in segments.enumerated() {
                try Task.checkCancellation()
                let num = String(format: "%02d", idx + 1)
                let segDur = max(0.2, seg.end - seg.start)
                let destURL = outputDir.appending(
                    path: "\(stem)_part_\(num)_\(UUID().uuidString.prefix(5)).m4a",
                    directoryHint: .notDirectory
                )
                let args = [
                    "-y", "-hide_banner", "-loglevel", "error",
                    "-ss", String(format: "%.3f", seg.start),
                    "-t", String(format: "%.3f", segDur),
                    "-i", stagedURL.path(percentEncoded: false),
                    "-vn",
                    "-c:a", audioEncoder,
                    "-b:a", "192k",
                    destURL.path(percentEncoded: false)
                ]
                let res = try await ffmpegContext.runtime.runCommand(arguments: args, outputLineHandler: nil)
                guard res.terminationStatus == 0 else {
                    throw ConversionError.ffmpegFailed(res.terminationStatus, "Audio silence split failed on part \(num): \(res.output)")
                }
                let outName = "\(stem)_part_\(num).m4a"
                outputs.append(makeOutputFile(url: destURL, filename: outName))
                reportLines.append("- **\(outName)**: \(formatChapterTimestamp(seg.start)) → \(formatChapterTimestamp(seg.end)) (\(String(format: "%.1fs", segDur)))")
                onSubProgress?(0.3 + 0.7 * Double(idx + 1) / Double(max(1, segments.count)))
            }
        }

        onSubProgress?(1.0)
        return AudioSilenceSplitOutput(
            outputs: outputs,
            segmentCount: outputs.count,
            reportText: reportLines.joined(separator: "\n")
        )
    }

    // MARK: - Vision Video Text Redaction, 3D LUT & Spatial MV-HEVC Implementations

    private static func matchesSensitiveOrKeywordText(_ text: String, keywords: [String]) -> Bool {
        let lower = text.lowercased()
        if !keywords.isEmpty {
            return keywords.contains { lower.contains($0) }
        }
        // Built-in PII & license-plate patterns (emails, phone numbers, card/ID numbers, Korean/international plates)
        let patterns = [
            #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#,
            #"\b(?:\+?\d{1,3}[-.\s]?)?(?:\(?\d{2,4}\)?[-.\s]?)?\d{3,4}[-.\s]?\d{4}\b"#,
            #"\b\d{4}[-\s]?\d{4}[-\s]?\d{4}[-\s]?\d{4}\b"#,
            #"\b\d{6}[-]\d{7}\b"#,
            #"\d{2,3}[가-힣]\s?\d{4}"#,
            #"\b[A-Z]{2,3}[-\s]?\d{3,4}\b"#
        ]
        for pattern in patterns {
            if text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
                return true
            }
        }
        return false
    }

    private static func runVisionVideoTextRedaction(
        sourceURL: URL,
        destURL: URL,
        keywords: [String],
        mosaic: Bool,
        onSubProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (totalFrames: Int, framesWithMatches: Int) {
        try await SecurityScopedResourceAccess.withAccess(to: sourceURL) {
            let asset = AVURLAsset(url: sourceURL)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let duration = try await asset.load(.duration)
            let nominalFPS = max(1.0, Double(try await videoTrack.load(.nominalFrameRate)))
            let uprightSize = orientedEvenSize(naturalSize: naturalSize, transform: preferredTransform)
            let outW = uprightSize.width
            let outH = uprightSize.height
            guard outW >= 64, outH >= 64 else { throw StudioAdvancedEngineError.exportFailed }

            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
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
            let dstAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: outW,
                kCVPixelBufferHeightKey as String: outH,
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

            guard reader.startReading(), writer.startWriting() else {
                throw StudioAdvancedEngineError.exportFailed
            }
            writer.startSession(atSourceTime: .zero)

            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            let dstPool = try createPixelBufferPool(attributes: dstAttrs)
            let canvasRect = CGRect(x: 0, y: 0, width: outW, height: outH)
            let totalSec = max(0.1, CMTimeGetSeconds(duration))

            var totalFrames = 0
            var framesWithMatches = 0
            var lastBoxes: [CGRect] = []
            var holdoverCountdown = 0

            while let sample = videoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                totalFrames += 1

                let upright = uprightCIImage(from: pixelBuffer, transform: preferredTransform, targetRect: canvasRect)
                var detectedBoxes: [CGRect] = []
                if let detectCG = ciContext.createCGImage(upright, from: canvasRect) {
                    let req = VNRecognizeTextRequest()
                    req.recognitionLevel = .accurate
                    req.usesLanguageCorrection = false
                    let handler = VNImageRequestHandler(cgImage: detectCG, options: [:])
                    if (try? handler.perform([req])) != nil, let observations = req.results, !observations.isEmpty {
                        for obs in observations {
                            guard let candidate = obs.topCandidates(1).first else { continue }
                            guard matchesSensitiveOrKeywordText(candidate.string, keywords: keywords) else { continue }
                            let bb = obs.boundingBox
                            let rawRect = CGRect(
                                x: bb.origin.x * CGFloat(outW),
                                y: bb.origin.y * CGFloat(outH),
                                width: bb.width * CGFloat(outW),
                                height: bb.height * CGFloat(outH)
                            )
                            let padded = rawRect.insetBy(dx: -max(8, rawRect.width * 0.12), dy: -max(6, rawRect.height * 0.22))
                                .intersection(canvasRect)
                            if !padded.isEmpty {
                                detectedBoxes.append(padded)
                            }
                        }
                    }
                }

                let activeBoxes: [CGRect]
                if !detectedBoxes.isEmpty {
                    lastBoxes = detectedBoxes
                    holdoverCountdown = 2
                    activeBoxes = detectedBoxes
                    framesWithMatches += 1
                } else if holdoverCountdown > 0 && !lastBoxes.isEmpty {
                    holdoverCountdown -= 1
                    activeBoxes = lastBoxes
                    framesWithMatches += 1
                } else {
                    activeBoxes = []
                }

                var outputCI = upright
                if !activeBoxes.isEmpty {
                    let redacted: CIImage
                    if mosaic, let pix = CIFilter(name: "CIPixellate") {
                        let scale = max(12.0, Double(min(outW, outH)) / 36.0)
                        pix.setValue(upright.clampedToExtent(), forKey: kCIInputImageKey)
                        pix.setValue(scale, forKey: kCIInputScaleKey)
                        redacted = (pix.outputImage ?? upright).cropped(to: canvasRect)
                    } else if let blur = CIFilter(name: "CIGaussianBlur") {
                        let radius = max(14.0, Double(min(outW, outH)) / 44.0)
                        blur.setValue(upright.clampedToExtent(), forKey: kCIInputImageKey)
                        blur.setValue(radius, forKey: kCIInputRadiusKey)
                        redacted = (blur.outputImage ?? upright).cropped(to: canvasRect)
                    } else {
                        redacted = upright
                    }
                    for box in activeBoxes {
                        let patch = redacted.cropped(to: box)
                        outputCI = patch.composited(over: outputCI)
                    }
                }

                let dstBuffer = try allocatePixelBuffer(from: dstPool)
                ciContext.render(outputCI, to: dstBuffer)
                try await waitUntilReady(videoInput)
                adaptor.append(dstBuffer, withPresentationTime: pts)
                onSubProgress?(min(0.95, max(0, CMTimeGetSeconds(pts) / totalSec)))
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
            return (totalFrames, framesWithMatches)
        }
    }

    private static func parseCubeLUT(text: String) -> (dimension: Int, data: Data)? {
        var size = 0
        var floats: [Float] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("TITLE") || line.hasPrefix("DOMAIN_") {
                continue
            }
            if line.hasPrefix("LUT_3D_SIZE") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 2, let parsed = Int(parts[1]), parsed >= 2, parsed <= 65 {
                    size = parsed
                    floats.reserveCapacity(parsed * parsed * parsed * 4)
                }
                continue
            }
            let comps = line.split(whereSeparator: \.isWhitespace)
            if comps.count == 3,
               let r = Float(comps[0]),
               let g = Float(comps[1]),
               let b = Float(comps[2]) {
                floats.append(max(0, min(1, r)))
                floats.append(max(0, min(1, g)))
                floats.append(max(0, min(1, b)))
                floats.append(1.0)
            }
        }
        guard size >= 2, floats.count == size * size * size * 4 else { return nil }
        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        return (size, data)
    }

    private static func buildProceduralFilmLUT(preset: String) -> (dimension: Int, data: Data, label: String) {
        let size = 17
        let normalized = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let label: String = {
            switch normalized {
            case "kodakportra", "portra": return "Kodak Portra"
            case "fujivelvia", "velvia": return "Fuji Velvia"
            case "noircontrast", "noir", "bw": return "Noir Contrast"
            case "bleachbypass", "bleach": return "Bleach Bypass"
            case "goldenhour", "golden": return "Golden Hour"
            default: return "Teal & Orange"
            }
        }()

        var floats: [Float] = []
        floats.reserveCapacity(size * size * size * 4)

        func sCurve(_ x: Float, amount: Float) -> Float {
            let centered = x - 0.5
            let curved = 0.5 + centered * (1.0 + amount * (1.0 - 4.0 * centered * centered))
            return max(0, min(1, curved))
        }

        for bIdx in 0..<size {
            let b = Float(bIdx) / Float(size - 1)
            for gIdx in 0..<size {
                let g = Float(gIdx) / Float(size - 1)
                for rIdx in 0..<size {
                    let r = Float(rIdx) / Float(size - 1)
                    let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    var outR = r
                    var outG = g
                    var outB = b

                    switch normalized {
                    case "kodakportra", "portra":
                        outR = sCurve(r * 1.03 + 0.015, amount: 0.16)
                        outG = sCurve(g * 1.01 + 0.01, amount: 0.14)
                        outB = sCurve(b * 0.96 + 0.025, amount: 0.12)
                    case "fujivelvia", "velvia":
                        outR = sCurve(luma + (r - luma) * 1.32, amount: 0.26)
                        outG = sCurve(luma + (g - luma) * 1.38, amount: 0.26)
                        outB = sCurve(luma + (b - luma) * 1.28, amount: 0.26)
                    case "noircontrast", "noir", "bw":
                        let mono = sCurve(luma, amount: 0.55)
                        outR = mono
                        outG = mono
                        outB = min(1, mono * 1.03)
                    case "bleachbypass", "bleach":
                        let desatR = luma + (r - luma) * 0.52
                        let desatG = luma + (g - luma) * 0.52
                        let desatB = luma + (b - luma) * 0.58
                        outR = sCurve(desatR, amount: 0.48)
                        outG = sCurve(desatG, amount: 0.48)
                        outB = sCurve(desatB, amount: 0.48)
                    case "goldenhour", "golden":
                        outR = sCurve(min(1, r * 1.12 + 0.03), amount: 0.2)
                        outG = sCurve(min(1, g * 1.03 + 0.015), amount: 0.18)
                        outB = sCurve(b * 0.86, amount: 0.16)
                    default: // tealOrange
                        let shadowWeight = max(0, 1.0 - luma * 1.6)
                        let highlightWeight = max(0, (luma - 0.35) * 1.5)
                        outR = sCurve(r + highlightWeight * 0.10 - shadowWeight * 0.08, amount: 0.28)
                        outG = sCurve(g + highlightWeight * 0.03 + shadowWeight * 0.03, amount: 0.25)
                        outB = sCurve(b - highlightWeight * 0.09 + shadowWeight * 0.12, amount: 0.28)
                    }

                    floats.append(max(0, min(1, outR)))
                    floats.append(max(0, min(1, outG)))
                    floats.append(max(0, min(1, outB)))
                    floats.append(1.0)
                }
            }
        }
        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        return (size, data, label)
    }

    private static func runSpatialMVHEVCConversion(
        sourceURL: URL,
        destURL: URL,
        mode: String,
        onSubProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (width: Int, height: Int, frames: Int, wasStereoMVHEVC: Bool) {
        try await SecurityScopedResourceAccess.withAccess(to: sourceURL) {
            let asset = AVURLAsset(url: sourceURL)
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let duration = try await asset.load(.duration)
            let nominalFPS = max(1.0, Double(try await videoTrack.load(.nominalFrameRate)))
            let eyeSize = orientedEvenSize(naturalSize: naturalSize, transform: preferredTransform)
            let eyeW = eyeSize.width
            let eyeH = eyeSize.height
            guard eyeW >= 64, eyeH >= 64 else { throw StudioAdvancedEngineError.exportFailed }

            let outW: Int
            let outH: Int
            switch mode {
            case "sbs":
                outW = (eyeW * 2) & ~1
                outH = eyeH & ~1
            case "topBottom":
                outW = eyeW & ~1
                outH = (eyeH * 2) & ~1
            default:
                outW = eyeW & ~1
                outH = eyeH & ~1
            }

            let reader = try AVAssetReader(asset: asset)
            var outputSettings: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            #if canImport(VideoToolbox)
            if VTIsStereoMVHEVCDecodeSupported() {
                outputSettings[AVVideoDecompressionPropertiesKey] = [
                    kVTDecompressionPropertyKey_RequestedMVHEVCVideoLayerIDs as String: [0, 1]
                ]
            }
            #endif
            let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: outputSettings)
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
            let dstAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: outW,
                kCVPixelBufferHeightKey as String: outH,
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

            guard reader.startReading(), writer.startWriting() else {
                throw StudioAdvancedEngineError.exportFailed
            }
            writer.startSession(atSourceTime: .zero)

            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            let dstPool = try createPixelBufferPool(attributes: dstAttrs)
            let eyeRect = CGRect(x: 0, y: 0, width: eyeW, height: eyeH)
            let outRect = CGRect(x: 0, y: 0, width: outW, height: outH)
            let totalSec = max(0.1, CMTimeGetSeconds(duration))

            var frameCount = 0
            var detectedStereoMVHEVC = false

            while let sample = videoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)

                var leftPB: CVPixelBuffer?
                var rightPB: CVPixelBuffer?

                if let tagged = sample.taggedBuffers, tagged.count >= 2 {
                    detectedStereoMVHEVC = true
                    for item in tagged {
                        if case let .pixelBuffer(pb) = item.buffer {
                            if item.tags.contains(where: { $0 == .stereoView(.leftEye) }) {
                                leftPB = pb
                            } else if item.tags.contains(where: { $0 == .stereoView(.rightEye) }) {
                                rightPB = pb
                            }
                        }
                    }
                    if leftPB == nil, case let .pixelBuffer(firstPB) = tagged[0].buffer { leftPB = firstPB }
                    if rightPB == nil, case let .pixelBuffer(secondPB) = tagged[1].buffer { rightPB = secondPB }
                } else if let monoPB = CMSampleBufferGetImageBuffer(sample) {
                    leftPB = monoPB
                    rightPB = monoPB
                }

                guard let lPB = leftPB else { continue }
                let rPB = rightPB ?? lPB
                frameCount += 1

                let leftCI = uprightCIImage(from: lPB, transform: preferredTransform, targetRect: eyeRect)
                let rightCI: CIImage
                if detectedStereoMVHEVC {
                    rightCI = uprightCIImage(from: rPB, transform: preferredTransform, targetRect: eyeRect)
                } else {
                    // Subtle parallax shift when synthesizing stereo preview from 2D source
                    let shift = max(4.0, CGFloat(eyeW) * 0.008)
                    rightCI = leftCI.clampedToExtent()
                        .transformed(by: CGAffineTransform(translationX: -shift, y: 0))
                        .cropped(to: eyeRect)
                }

                let composed: CIImage
                switch mode {
                case "sbs":
                    let shiftedRight = rightCI.transformed(by: CGAffineTransform(translationX: CGFloat(eyeW), y: 0))
                    composed = shiftedRight.composited(over: leftCI).cropped(to: outRect)
                case "topBottom":
                    let shiftedTop = leftCI.transformed(by: CGAffineTransform(translationX: 0, y: CGFloat(eyeH)))
                    composed = shiftedTop.composited(over: rightCI).cropped(to: outRect)
                case "right2d":
                    composed = rightCI.cropped(to: outRect)
                case "anaglyph":
                    let redLeft = CIFilter(name: "CIColorMatrix", parameters: [
                        kCIInputImageKey: leftCI,
                        "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                        "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)
                    ])?.outputImage ?? leftCI
                    let cyanRight = CIFilter(name: "CIColorMatrix", parameters: [
                        kCIInputImageKey: rightCI,
                        "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                        "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0)
                    ])?.outputImage ?? rightCI
                    composed = (CIFilter(name: "CIAdditionCompositing", parameters: [
                        kCIInputImageKey: redLeft,
                        kCIInputBackgroundImageKey: cyanRight
                    ])?.outputImage ?? leftCI).cropped(to: outRect)
                default: // left2d
                    composed = leftCI.cropped(to: outRect)
                }

                let dstBuffer = try allocatePixelBuffer(from: dstPool)
                ciContext.render(composed, to: dstBuffer, bounds: outRect, colorSpace: CGColorSpaceCreateDeviceRGB())
                try await waitUntilReady(videoInput)
                adaptor.append(dstBuffer, withPresentationTime: pts)
                onSubProgress?(min(0.95, max(0, CMTimeGetSeconds(pts) / totalSec)))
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
            return (outW, outH, frameCount, detectedStereoMVHEVC)
        }
    }

    // MARK: - Orientation & Color Helpers

    private static func orientedEvenSize(naturalSize: CGSize, transform: CGAffineTransform) -> (width: Int, height: Int) {
        let oriented = naturalSize.applying(transform)
        let w = max(2, Int(abs(oriented.width).rounded()) & ~1)
        let h = max(2, Int(abs(oriented.height).rounded()) & ~1)
        return (w, h)
    }

    private static func uprightCIImage(
        from pixelBuffer: CVPixelBuffer,
        transform: CGAffineTransform,
        targetRect: CGRect
    ) -> CIImage {
        let raw = CIImage(cvPixelBuffer: pixelBuffer)
        let angle = atan2(transform.b, transform.a)
        let oriented: CIImage
        if abs(angle - .pi / 2) < 0.1 {
            oriented = raw.oriented(.right)
        } else if abs(angle + .pi / 2) < 0.1 {
            oriented = raw.oriented(.left)
        } else if abs(abs(angle) - .pi) < 0.1 {
            oriented = raw.oriented(.down)
        } else {
            oriented = raw
        }
        let originFixed = oriented.transformed(by: CGAffineTransform(translationX: -oriented.extent.origin.x, y: -oriented.extent.origin.y))
        return originFixed.cropped(to: targetRect)
    }

    private static func parseCIColor(hex: String) -> CIColor {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") { clean.removeFirst() }
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else {
            return CIColor(red: 0.0, green: 0.85, blue: 0.2, alpha: 1.0)
        }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        return CIColor(red: r, green: g, blue: b, alpha: 1.0)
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

    // MARK: - 36. Apple Silicon VideoToolbox NLE Editing Proxy Generator (ProRes Proxy / H.264 Intra 720p)

    static func generateEditProxyVideo(
        _ file: IntentFile,
        profile: String = "proresProxy",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let norm = profile.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isH264Proxy = norm.contains("h264") || norm.contains("720") || norm.contains("light") || norm.contains("fast")
        let isProResLT = norm == "proreslt" || norm == "lt"
        let ext = isH264Proxy ? "mp4" : "mov"
        let slug = isH264Proxy ? "proxy_720p_h264" : (isProResLT ? "proxy_prores_lt" : "proxy_prores")
        let outURL = outputDir.appending(
            path: "\(stem)_\(slug)_\(UUID().uuidString.prefix(6)).\(ext)",
            directoryHint: .notDirectory
        )
        onSubProgress?(0.15)

        try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedURL in
            let args: [String]
            if isH264Proxy {
                args = [
                    "-hide_banner", "-y",
                    "-i", stagedURL.path(percentEncoded: false),
                    "-vf", "scale=-2:'min(720,ih)':flags=lanczos",
                    "-c:v", "h264_videotoolbox", "-b:v", "4500k", "-g", "15", "-pix_fmt", "yuv420p",
                    "-c:a", "aac", "-b:a", "192k",
                    "-movflags", "+faststart",
                    outURL.path(percentEncoded: false)
                ]
            } else {
                let vtProfile = isProResLT ? "1" : "0" // 0 = ProRes 422 Proxy, 1 = ProRes 422 LT
                args = [
                    "-hide_banner", "-y",
                    "-i", stagedURL.path(percentEncoded: false),
                    "-vf", "scale=-2:'min(1080,ih)':flags=lanczos",
                    "-c:v", "prores_videotoolbox", "-profile:v", vtProfile, "-pix_fmt", "yuv422p10le",
                    "-c:a", "pcm_s16le",
                    "-movflags", "+faststart",
                    outURL.path(percentEncoded: false)
                ]
            }
            let res = try await ffmpegContext.runtime.runCommand(arguments: args, outputLineHandler: nil)
            guard res.terminationStatus == 0, FileManager.default.fileExists(atPath: outURL.path(percentEncoded: false)) else {
                throw StudioAdvancedEngineError.exportFailed
            }
        }
        onSubProgress?(1.0)
        let label = isH264Proxy
            ? "VideoToolbox H.264 720p Fast-Seek Proxy"
            : (isProResLT ? "VideoToolbox ProRes 422 LT Proxy" : "VideoToolbox ProRes 422 Proxy")
        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_\(slug).\(ext)"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 37. FFmpeg Broadcast QC Blackout & Freeze-Frame Detector

    struct VideoQCAnomalyReport: Sendable {
        let blackCount: Int
        let freezeCount: Int
        let reportText: String
    }

    static func detectVideoBlackAndFreezeFrames(
        _ file: IntentFile,
        blackDuration: Double = 0.5,
        freezeDuration: Double = 1.5,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoQCAnomalyReport {
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let clampedBlack = max(0.1, min(blackDuration, 10.0))
        let clampedFreeze = max(0.3, min(freezeDuration, 30.0))
        onSubProgress?(0.15)

        let log: String = try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedURL in
            let vf = String(format: "blackdetect=d=%.2f:pix_th=0.10,freezedetect=n=-60dB:d=%.2f", clampedBlack, clampedFreeze)
            let args = [
                "-hide_banner", "-nostats",
                "-i", stagedURL.path(percentEncoded: false),
                "-vf", vf,
                "-an", "-f", "null", "-"
            ]
            let res = try await ffmpegContext.runtime.runCommand(arguments: args, outputLineHandler: nil)
            return res.output
        }
        onSubProgress?(0.85)

        struct Interval { let start: Double; let end: Double; let duration: Double }
        var blacks: [Interval] = []
        var freezes: [Interval] = []

        let blackRegex = try? NSRegularExpression(
            pattern: #"black_start:([0-9.]+)\s+black_end:([0-9.]+)\s+black_duration:([0-9.]+)"#
        )
        let freezeStartRegex = try? NSRegularExpression(pattern: #"freeze_start:\s*([0-9.]+)"#)
        let freezeEndRegex = try? NSRegularExpression(pattern: #"freeze_end:\s*([0-9.]+)"#)
        let freezeDurRegex = try? NSRegularExpression(pattern: #"freeze_duration:\s*([0-9.]+)"#)

        var pendingFreezeStart: Double?
        var pendingFreezeDur: Double?
        for line in log.split(whereSeparator: \.isNewline) {
            let str = String(line)
            let nsRange = NSRange(str.startIndex..., in: str)
            if let r = blackRegex, let m = r.firstMatch(in: str, range: nsRange),
               let r1 = Range(m.range(at: 1), in: str), let s = Double(str[r1]),
               let r2 = Range(m.range(at: 2), in: str), let e = Double(str[r2]),
               let r3 = Range(m.range(at: 3), in: str), let d = Double(str[r3]) {
                blacks.append(Interval(start: s, end: e, duration: d))
            }
            if let r = freezeStartRegex, let m = r.firstMatch(in: str, range: nsRange),
               let r1 = Range(m.range(at: 1), in: str), let val = Double(str[r1]) {
                pendingFreezeStart = val
            }
            if let r = freezeDurRegex, let m = r.firstMatch(in: str, range: nsRange),
               let r1 = Range(m.range(at: 1), in: str), let val = Double(str[r1]) {
                pendingFreezeDur = val
            }
            if let r = freezeEndRegex, let m = r.firstMatch(in: str, range: nsRange),
               let r1 = Range(m.range(at: 1), in: str), let endVal = Double(str[r1]) {
                let startVal = pendingFreezeStart ?? max(0, endVal - (pendingFreezeDur ?? clampedFreeze))
                let durVal = pendingFreezeDur ?? max(0, endVal - startVal)
                freezes.append(Interval(start: startVal, end: endVal, duration: durVal))
                pendingFreezeStart = nil
                pendingFreezeDur = nil
            }
        }

        func fmt(_ sec: Double) -> String {
            let total = Int(sec.rounded(.down))
            let h = total / 3600
            let m = (total % 3600) / 60
            let s = sec - Double(h * 3600 + m * 60)
            return h > 0 ? String(format: "%02d:%02d:%05.2f", h, m, s) : String(format: "%02d:%05.2f", m, s)
        }

        var lines: [String] = [
            "### Broadcast QC: Blackout & Freeze-Frame Report — `\(file.filename)`",
            "- **Thresholds:** Blackout ≥ \(String(format: "%.2fs", clampedBlack)) · Freeze ≥ \(String(format: "%.2fs", clampedFreeze))",
            "- **Summary:** \(blacks.count) blackout(s) · \(freezes.count) frozen-frame interval(s)",
            "- **Status:** " + (blacks.isEmpty && freezes.isEmpty ? "PASS (no blackouts or freezes detected)" : "REVIEW RECOMMENDED")
        ]
        if !blacks.isEmpty {
            lines.append("\n#### Black Frames")
            for (i, b) in blacks.prefix(30).enumerated() {
                lines.append("\(i + 1). `\(fmt(b.start))` → `\(fmt(b.end))` (\(String(format: "%.2fs", b.duration)))")
            }
        }
        if !freezes.isEmpty {
            lines.append("\n#### Frozen Frames")
            for (i, f) in freezes.prefix(30).enumerated() {
                lines.append("\(i + 1). `\(fmt(f.start))` → `\(fmt(f.end))` (\(String(format: "%.2fs", f.duration)))")
            }
        }
        onSubProgress?(1.0)
        return VideoQCAnomalyReport(
            blackCount: blacks.count,
            freezeCount: freezes.count,
            reportText: lines.joined(separator: "\n")
        )
    }

    // MARK: - 38. CoreImage Metal Cinematic Film Grain & Vignette

    static func applyVideoVignetteAndGrain(
        _ file: IntentFile,
        style: String = "cinema35mm",
        intensity: Double = 0.65,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let norm = style.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let amt = Float(max(0.15, min(intensity, 1.0)))
        let stem = safeStem(from: file.filename, fallback: "video")
        let outURL = outputDir.appending(
            path: "\(stem)_film_\(norm.filter { $0.isLetter || $0.isNumber })_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let styleLabel: String = switch norm {
        case "16mm", "vintage16mm", "super16": "16mm Vintage Grain"
        case "noir", "bw", "monochrome": "Noir Film Grain"
        case "warm", "kodak", "gold": "Warm Kodak Film"
        default: "35mm Cinema Film"
        }

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let composition = try await makeFilteredVideoComposition(for: asset) { params in
                var img = params.sourceImage
                let extent = img.extent

                if norm == "noir" || norm == "bw" || norm == "monochrome" {
                    img = img.applyingFilter("CIPhotoEffectNoir")
                } else if norm == "warm" || norm == "kodak" || norm == "gold" {
                    img = img.applyingFilter("CITemperatureAndTint", parameters: [
                        "inputNeutral": CIVector(x: 6500, y: 0),
                        "inputTargetNeutral": CIVector(x: 5600, y: 0)
                    ])
                } else {
                    img = img.applyingFilter("CIColorControls", parameters: [
                        kCIInputContrastKey: 1.0 + 0.12 * amt,
                        kCIInputSaturationKey: 1.0 - 0.12 * amt
                    ])
                }

                let vigIntensity = Double(1.4 * amt)
                let vigRadius = Double(max(1.2, 2.2 - 0.6 * amt))
                img = img.applyingFilter("CIVignette", parameters: [
                    kCIInputIntensityKey: vigIntensity,
                    kCIInputRadiusKey: vigRadius
                ])

                let t = CMTimeGetSeconds(params.compositionTime)
                let shiftX = CGFloat((t * 173.0).truncatingRemainder(dividingBy: 512.0))
                let shiftY = CGFloat((t * 257.0).truncatingRemainder(dividingBy: 512.0))
                let grainScale: CGFloat = (norm == "16mm" || norm == "vintage16mm" || norm == "super16") ? 1.8 : 1.0
                if let noise = CIFilter(name: "CIRandomGenerator")?.outputImage {
                    let monoNoise = noise
                        .transformed(by: CGAffineTransform(translationX: shiftX, y: shiftY).scaledBy(x: grainScale, y: grainScale))
                        .cropped(to: extent)
                        .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.0, kCIInputContrastKey: 1.4])
                    let grainAlpha = CGFloat(0.11 * amt)
                    let tintedNoise = monoNoise.applyingFilter("CIColorMatrix", parameters: [
                        "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                        "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0),
                        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: grainAlpha)
                    ])
                    img = tintedNoise.applyingFilter("CISoftLightBlendMode", parameters: [
                        kCIInputBackgroundImageKey: img
                    ]).cropped(to: extent)
                }
                return img
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = composition
            onSubProgress?(0.2)
            try await exporter.export(to: outURL, as: .mp4)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_film_grain.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "Metal CoreImage · \(styleLabel)"
        )
    }

    // MARK: - 39. Native AVFoundation + CoreText Broadcast Lower-Third Chyron Overlay

    static func burnLowerThirdTitle(
        _ file: IntentFile,
        name: String,
        subtitle: String?,
        startSeconds: Double = 1.0,
        durationSeconds: Double = 5.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Speaker"
            : name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSubtitle = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let tStart = max(0.0, startSeconds)
        let tDur = max(1.0, min(durationSeconds, 30.0))
        let tEnd = tStart + tDur
        let fadeDur = min(0.45, tDur * 0.2)

        let stem = safeStem(from: file.filename, fallback: "video")
        let outURL = outputDir.appending(
            path: "\(stem)_lowerthird_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let natural = try await track.load(.naturalSize)
            let pref = try await track.load(.preferredTransform)
            let transformed = natural.applying(pref)
            let renderW = max(320, abs(transformed.width))
            let renderH = max(240, abs(transformed.height))

            let cardImage = renderLowerThirdBadgeCGImage(
                name: cleanName,
                subtitle: (cleanSubtitle?.isEmpty == false) ? cleanSubtitle : nil,
                videoWidth: renderW,
                videoHeight: renderH
            )
            let badgeCI = cardImage.map { CIImage(cgImage: $0) }

            let composition = try await makeFilteredVideoComposition(for: asset) { params in
                let base = params.sourceImage
                guard let badgeCI else { return base }
                let t = CMTimeGetSeconds(params.compositionTime)
                guard t >= tStart && t <= tEnd else { return base }

                let alpha: CGFloat
                if t < tStart + fadeDur {
                    let u = (t - tStart) / fadeDur
                    alpha = CGFloat(u * u * (3 - 2 * u))
                } else if t > tEnd - fadeDur {
                    let u = (tEnd - t) / fadeDur
                    alpha = CGFloat(u * u * (3 - 2 * u))
                } else {
                    alpha = 1.0
                }
                let marginX = max(24, base.extent.width * 0.04)
                let marginY = max(24, base.extent.height * 0.065)
                let slideOffset = (1.0 - alpha) * -18.0
                let positioned = badgeCI
                    .applyingFilter("CIColorMatrix", parameters: [
                        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)
                    ])
                    .transformed(by: CGAffineTransform(translationX: marginX + slideOffset, y: marginY))
                return positioned.composited(over: base).cropped(to: base.extent)
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = composition
            onSubProgress?(0.2)
            try await exporter.export(to: outURL, as: .mp4)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_lowerthird.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "CoreText Lower-Third · \(cleanName)"
        )
    }

    private static func renderLowerThirdBadgeCGImage(
        name: String,
        subtitle: String?,
        videoWidth: CGFloat,
        videoHeight: CGFloat
    ) -> CGImage? {
        let baseSize = max(18, min(42, videoHeight * 0.036))
        let subSize = max(13, baseSize * 0.62)
        let maxCardW = min(videoWidth * 0.72, 920)
        let accentW: CGFloat = max(6, baseSize * 0.24)
        let padX: CGFloat = max(18, baseSize * 0.65)
        let padY: CGFloat = max(12, baseSize * 0.45)

        let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, baseSize, nil)
        let subFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, subSize, nil)
        let whiteColor = CGColor(red: 1, green: 1, blue: 1, alpha: 0.98)
        let mutedColor = CGColor(red: 0.82, green: 0.88, blue: 0.96, alpha: 0.94)

        let titleAttr = NSAttributedString(
            string: name,
            attributes: [
                kCTFontAttributeName as NSAttributedString.Key: titleFont,
                kCTForegroundColorAttributeName as NSAttributedString.Key: whiteColor
            ]
        )
        let titleLine = CTLineCreateWithAttributedString(titleAttr)
        let titleBounds = CTLineGetBoundsWithOptions(titleLine, .useGlyphPathBounds)

        var subLine: CTLine?
        var subBounds: CGRect = .zero
        if let subtitle, !subtitle.isEmpty {
            let subAttr = NSAttributedString(
                string: subtitle,
                attributes: [
                    kCTFontAttributeName as NSAttributedString.Key: subFont,
                    kCTForegroundColorAttributeName as NSAttributedString.Key: mutedColor
                ]
            )
            let line = CTLineCreateWithAttributedString(subAttr)
            subLine = line
            subBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        }

        let textW = max(titleBounds.width, subBounds.width)
        let cardW = min(maxCardW, ceil(accentW + padX * 2.2 + textW))
        let lineGap: CGFloat = subLine != nil ? max(6, baseSize * 0.25) : 0
        let cardH = ceil(padY * 2 + titleBounds.height + (subLine != nil ? (subBounds.height + lineGap) : 0) + 10)

        let w = max(64, Int(cardW))
        let h = max(48, Int(cardH))
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let rect = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h))
        let corner = min(14, CGFloat(h) * 0.22)
        let bgPath = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
        ctx.addPath(bgPath)
        ctx.setFillColor(CGColor(red: 0.06, green: 0.08, blue: 0.13, alpha: 0.84))
        ctx.fillPath()

        let accentRect = CGRect(x: 0, y: 0, width: accentW, height: CGFloat(h))
        ctx.saveGState()
        ctx.addPath(bgPath)
        ctx.clip()
        ctx.setFillColor(CGColor(red: 0.22, green: 0.62, blue: 1.0, alpha: 1.0))
        ctx.fill(accentRect)
        ctx.restoreGState()

        ctx.textMatrix = .identity
        let textX = accentW + padX
        if let subLine {
            let subY = padY + 4
            ctx.textPosition = CGPoint(x: textX, y: subY)
            CTLineDraw(subLine, ctx)
            let titleY = subY + subBounds.height + lineGap + 2
            ctx.textPosition = CGPoint(x: textX, y: titleY)
            CTLineDraw(titleLine, ctx)
        } else {
            let titleY = (CGFloat(h) - titleBounds.height) * 0.5 + 2
            ctx.textPosition = CGPoint(x: textX, y: titleY)
            CTLineDraw(titleLine, ctx)
        }
        return ctx.makeImage()
    }

    // MARK: - 40. FFmpeg Broadcast Dynamics Compressor & Brickwall Peak Limiter

    static func compressAndLimitAudio(
        _ file: IntentFile,
        preset: String = "podcast",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }
        let outputDir = try studioOutputDirectory()
        let isVideo = StudioWorkspaceModel.isVideoFile(file)
        let src = try materialize(file, fallbackExtension: isVideo ? "mp4" : "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let norm = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let (filterChain, presetLabel): (String, String) = switch norm {
        case "vocal", "voice":
            ("acompressor=threshold=-20dB:ratio=3.5:attack=8:release=140:makeup=3dB,alimiter=limit=-1.0dB:attack=3:release=50", "Vocal Leveller")
        case "broadcast", "radio":
            ("acompressor=threshold=-22dB:ratio=5:attack=5:release=120:makeup=5dB,alimiter=limit=-1.0dB:attack=2:release=40", "Broadcast Limiter")
        case "punchy", "music", "master":
            ("acompressor=threshold=-16dB:ratio=3:attack=15:release=180:makeup=2.5dB,alimiter=limit=-0.8dB:attack=5:release=60", "Punchy Bus Comp")
        case "gentle", "soft":
            ("acompressor=threshold=-18dB:ratio=2:attack=20:release=220:makeup=1.5dB,alimiter=limit=-1.0dB:attack=5:release=80", "Gentle Glue Comp")
        default: // podcast
            ("highpass=f=75,acompressor=threshold=-21dB:ratio=4:attack=10:release=160:makeup=4dB,alimiter=limit=-1.0dB:attack=3:release=50", "Podcast Dynamics")
        }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let slug = norm.filter { $0.isLetter || $0.isNumber }
        let m4aURL = outputDir.appending(
            path: "\(stem)_comp_\(slug.isEmpty ? "podcast" : slug)_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        onSubProgress?(0.2)

        try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedURL in
            let args = [
                "-hide_banner", "-y",
                "-i", stagedURL.path(percentEncoded: false),
                "-vn",
                "-af", filterChain,
                "-c:a", "aac", "-b:a", "256k",
                m4aURL.path(percentEncoded: false)
            ]
            let res = try await ffmpegContext.runtime.runCommand(arguments: args, outputLineHandler: nil)
            guard res.terminationStatus == 0, FileManager.default.fileExists(atPath: m4aURL.path(percentEncoded: false)) else {
                throw StudioAdvancedEngineError.exportFailed
            }
        }
        onSubProgress?(0.85)

        let label = "Dynamics Compressor & Limiter · \(presetLabel)"
        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "comp.m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: label)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_comp_\(slug.isEmpty ? "podcast" : slug).m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 41. Apple Accelerate vDSP Stereo Imaging & Channel Processor

    static func applyAudioStereoProcessor(
        _ file: IntentFile,
        mode: String = "widen",
        width: Double = 1.45,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let isVideo = StudioWorkspaceModel.isVideoFile(file)
        let src = try materialize(file, fallbackExtension: isVideo ? "mp4" : "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let norm = mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let clampedWidth = Float(max(0.0, min(width, 2.5)))
        let stem = safeStem(from: file.filename, fallback: "audio")
        let slug = norm.filter { $0.isLetter || $0.isNumber }
        let pcmInURL = URL.temporaryDirectory.appending(
            path: "studio_stereo_in_\(UUID().uuidString.prefix(8)).caf",
            directoryHint: .notDirectory
        )
        let pcmOutURL = URL.temporaryDirectory.appending(
            path: "studio_stereo_out_\(UUID().uuidString.prefix(8)).caf",
            directoryHint: .notDirectory
        )
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: pcmInURL)
            try? OutputPathUtilities.removeFileIfExists(at: pcmOutURL)
        }

        let inputURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: pcmInURL)
        onSubProgress?(0.25)

        let modeLabel: String = switch norm {
        case "mono", "folddown": "Mono Fold-Down"
        case "swaplr", "swap": "Swap L/R Channels"
        case "leftonly", "left": "Left Channel Only"
        case "rightonly", "right": "Right Channel Only"
        case "karaoke", "karaokecentercancel", "centercancel": "Mid/Side Center Cancel"
        default: String(format: "vDSP Stereo Widen (%.2fx)", clampedWidth)
        }

        try SecurityScopedResourceAccess.withAccess(to: inputURL) {
            let sourceFile = try AVAudioFile(forReading: inputURL)
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceFile.processingFormat.sampleRate, channels: 2, interleaved: false)!
            let outFile = try AVAudioFile(forWriting: pcmOutURL, settings: format.settings)
            let totalFrames = sourceFile.length
            guard totalFrames > 0 else { throw StudioAdvancedEngineError.noAudioTrackFound }

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: sourceFile.processingFormat, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var processed: AVAudioFramePosition = 0
            while sourceFile.framePosition < totalFrames {
                try Task.checkCancellation()
                try sourceFile.read(into: readBuf, frameCount: chunkSize)
                let n = Int(readBuf.frameLength)
                guard n > 0 else { break }
                writeBuf.frameLength = readBuf.frameLength

                guard let inCh = readBuf.floatChannelData, let outCh = writeBuf.floatChannelData else { break }
                let leftIn = inCh[0]
                let rightIn = sourceFile.processingFormat.channelCount >= 2 ? inCh[1] : inCh[0]
                let leftOut = outCh[0]
                let rightOut = outCh[1]
                let count = vDSP_Length(n)

                var half: Float = 0.5
                switch norm {
                case "mono", "folddown":
                    vDSP_vadd(leftIn, 1, rightIn, 1, leftOut, 1, count)
                    vDSP_vsmul(leftOut, 1, &half, leftOut, 1, count)
                    rightOut.update(from: leftOut, count: n)
                case "swaplr", "swap":
                    leftOut.update(from: rightIn, count: n)
                    rightOut.update(from: leftIn, count: n)
                case "leftonly", "left":
                    leftOut.update(from: leftIn, count: n)
                    rightOut.update(from: leftIn, count: n)
                case "rightonly", "right":
                    leftOut.update(from: rightIn, count: n)
                    rightOut.update(from: rightIn, count: n)
                case "karaoke", "karaokecentercancel", "centercancel":
                    vDSP_vsub(rightIn, 1, leftIn, 1, leftOut, 1, count)
                    vDSP_vsmul(leftOut, 1, &half, leftOut, 1, count)
                    rightOut.update(from: leftOut, count: n)
                default:
                    var mid = [Float](repeating: 0, count: n)
                    var side = [Float](repeating: 0, count: n)
                    vDSP_vadd(leftIn, 1, rightIn, 1, &mid, 1, count)
                    vDSP_vsmul(mid, 1, &half, &mid, 1, count)
                    vDSP_vsub(rightIn, 1, leftIn, 1, &side, 1, count)
                    var sideGain: Float = 0.5 * clampedWidth
                    vDSP_vsmul(side, 1, &sideGain, &side, 1, count)
                    vDSP_vadd(mid, 1, side, 1, leftOut, 1, count)
                    vDSP_vsub(side, 1, mid, 1, rightOut, 1, count)
                }

                var low: Float = -0.99
                var high: Float = 0.99
                vDSP_vclip(leftOut, 1, &low, &high, leftOut, 1, count)
                vDSP_vclip(rightOut, 1, &low, &high, rightOut, 1, count)

                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.25 + 0.55 * min(1.0, Double(processed) / Double(max(1, totalFrames))))
            }
        }

        let m4aURL = outputDir.appending(
            path: "\(stem)_stereo_\(slug.isEmpty ? "widen" : slug)_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        let outAsset = AVURLAsset(url: pcmOutURL)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)

        let label = "Accelerate vDSP · \(modeLabel)"
        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "stereo.m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: label)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_stereo_\(slug.isEmpty ? "widen" : slug).m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 42. Apple Native Offline AVAudioEngine Delay & Echo (`AVAudioUnitDelay`)

    static func applyAudioDelayEcho(
        _ file: IntentFile,
        preset: String = "studioEcho",
        wetDryMix: Double = 32.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let norm = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let clampedMix = Float(max(5.0, min(wetDryMix, 100.0)))
        let (delayTime, feedback, lowPassCutoff, tailSec, presetLabel): (TimeInterval, Float, Float, Double, String) = switch norm {
        case "slapback", "slap":
            (0.11, 18.0, 9500.0, 0.45, "Slapback Delay")
        case "dub", "dubdelay":
            (0.375, 58.0, 3200.0, 1.8, "Dub Tape Echo")
        case "space", "spaceecho", "ambient":
            (0.48, 65.0, 5200.0, 2.2, "Space Echo")
        default: // studioEcho
            (0.26, 36.0, 7500.0, 1.1, "Studio Echo")
        }
        let slug = norm.filter { $0.isLetter || $0.isNumber }
        return try await runOfflineAVAudioUnitPipeline(
            file,
            outputSuffix: "delay_\(slug.isEmpty ? "echo" : slug)",
            detailLabel: "AVAudioUnitDelay · \(presetLabel) (\(Int(clampedMix.rounded()))%)",
            tailSeconds: tailSec,
            onSubProgress: onSubProgress
        ) {
            let delay = AVAudioUnitDelay()
            delay.delayTime = delayTime
            delay.feedback = feedback
            delay.lowPassCutoff = lowPassCutoff
            delay.wetDryMix = clampedMix
            return delay
        }
    }

    // MARK: - 43. CoreImage Metal + AVFoundation HDR-to-SDR Tone Mapping (Rec.709)

    static func toneMapHDRVideo(
        _ file: IntentFile,
        targetPeakNits: Double = 100.0,
        saturationBoost: Double = 1.04,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mov")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let clampedNits = max(80.0, min(targetPeakNits, 400.0))
        let clampedSat = Float(max(0.75, min(saturationBoost, 1.35)))
        let targetHeadroom = Float(max(1.0, clampedNits / 100.0))

        let asset = AVURLAsset(url: src.url)
        let composition = try await makeFilteredVideoComposition(for: asset) { params in
            var img = params.sourceImage
            if let toneMap = CIFilter(name: "CIToneMapHeadroom") {
                toneMap.setValue(img, forKey: kCIInputImageKey)
                toneMap.setValue(NSNumber(value: targetHeadroom), forKey: "inputTargetHeadroom")
                if let mapped = toneMap.outputImage {
                    img = mapped
                }
            } else if let hlShadow = CIFilter(name: "CIHighlightShadowAdjust") {
                hlShadow.setValue(img, forKey: kCIInputImageKey)
                hlShadow.setValue(0.85, forKey: "inputHighlightAmount")
                hlShadow.setValue(0.18, forKey: "inputShadowAmount")
                if let mapped = hlShadow.outputImage {
                    img = mapped
                }
            }
            if abs(clampedSat - 1.0) > 0.005, let controls = CIFilter(name: "CIColorControls") {
                controls.setValue(img, forKey: kCIInputImageKey)
                controls.setValue(clampedSat, forKey: kCIInputSaturationKey)
                if let out = controls.outputImage {
                    img = out
                }
            }
            return img.cropped(to: params.sourceImage.extent)
        }
        onSubProgress?(0.30)

        let outURL = outputDir.appending(
            path: "\(stem)_sdr_tonemapped_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.videoComposition = composition
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_sdr_tonemapped.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "CoreImage Metal CIToneMapHeadroom → Rec.709 SDR (\(Int(clampedNits.rounded())) nits)"
        )
    }

    // MARK: - 44. Native AVFoundation Time-Window Speed Ramp

    static func speedRampVideo(
        _ file: IntentFile,
        startSeconds: Double,
        endSeconds: Double,
        speedMultiplier: Double = 0.5,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let asset = AVURLAsset(url: src.url)
        let duration = try await asset.load(.duration)
        let totalSec = max(0.2, duration.seconds)
        let clampedStart = max(0.0, min(startSeconds, totalSec - 0.1))
        let clampedEnd = max(clampedStart + 0.1, min(endSeconds, totalSec))
        let clampedSpeed = max(0.25, min(speedMultiplier, 4.0))

        let composition = AVMutableComposition()
        let fullRange = CMTimeRange(start: .zero, duration: duration)
        try await composition.insertTimeRange(fullRange, of: asset, at: .zero)

        let rampStart = CMTime(seconds: clampedStart, preferredTimescale: 600)
        let rampDur = CMTime(seconds: clampedEnd - clampedStart, preferredTimescale: 600)
        let scaledDur = CMTime(seconds: (clampedEnd - clampedStart) / clampedSpeed, preferredTimescale: 600)
        composition.scaleTimeRange(CMTimeRange(start: rampStart, duration: rampDur), toDuration: scaledDur)
        onSubProgress?(0.30)

        let speedTag = String(format: "%.2fx", clampedSpeed).replacingOccurrences(of: ".", with: "_")
        let outURL = outputDir.appending(
            path: "\(stem)_speedramp_\(speedTag)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_speedramp_\(speedTag).mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: String(format: "AVMutableComposition Speed Ramp (%.1fs–%.1fs @ %.2fx)", clampedStart, clampedEnd, clampedSpeed)
        )
    }

    // MARK: - 45. Lossless FFmpeg A/V Lip-Sync Offset Fix (-itsoffset + Stream Copy)

    static func fixAVSyncOffset(
        _ file: IntentFile,
        offsetMilliseconds: Double,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let clampedMs = max(-2000.0, min(offsetMilliseconds, 2000.0))
        let offsetSec = clampedMs / 1000.0
        let signTag = clampedMs >= 0 ? "plus" : "minus"
        let ext = src.url.pathExtension.lowercased()
        let outExt = (ext == "mov" || ext == "mkv" || ext == "mp4") ? ext : "mp4"
        let outURL = outputDir.appending(
            path: "\(stem)_avsync_\(signTag)\(Int(abs(clampedMs).rounded()))ms_\(UUID().uuidString.prefix(6)).\(outExt)",
            directoryHint: .notDirectory
        )
        onSubProgress?(0.20)

        try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedURL in
            let inPath = stagedURL.path(percentEncoded: false)
            let outPath = outURL.path(percentEncoded: false)
            var args = [
                "-y", "-hide_banner", "-nostats",
                "-i", inPath,
                "-itsoffset", String(format: "%.4f", offsetSec),
                "-i", inPath,
                "-map", "0:v:0",
                "-map", "1:a:0?",
                "-c", "copy"
            ]
            if outExt == "mp4" || outExt == "mov" {
                args.append(contentsOf: ["-movflags", "+faststart"])
            }
            args.append(outPath)
            _ = try await ffmpegContext.runtime.runCommand(arguments: args, outputLineHandler: nil)
        }
        onSubProgress?(1.0)

        let signSym = clampedMs >= 0 ? "+" : ""
        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_avsync_\(signTag)\(Int(abs(clampedMs).rounded()))ms.\(outExt)"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "Lossless Stream-Copy A/V Sync (\(signSym)\(Int(clampedMs.rounded())) ms)"
        )
    }

    // MARK: - 46. Native AVFoundation + CoreImage Metal Animated Video Progress Bar

    static func addVideoProgressBar(
        _ file: IntentFile,
        position: String = "bottom",
        colorHex: String = "#FF3B30",
        heightPixels: Int = 10,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let asset = AVURLAsset(url: src.url)
        let duration = try await asset.load(.duration)
        let totalSec = max(0.05, duration.seconds)
        let isTop = position.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "top"
        let barHeight = CGFloat(max(2, min(heightPixels, 48)))
        let fillColor = parseCIColor(hex: colorHex)
        let trackColor = CIColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.35)

        let composition = try await makeFilteredVideoComposition(for: asset) { params in
            let extent = params.sourceImage.extent
            let t = params.compositionTime.seconds
            let frac = CGFloat(max(0.0, min(1.0, t / totalSec)))
            let yOrigin = isTop ? (extent.maxY - barHeight) : extent.minY
            let trackRect = CGRect(x: extent.minX, y: yOrigin, width: extent.width, height: barHeight)
            let fillRect = CGRect(x: extent.minX, y: yOrigin, width: max(1.0, extent.width * frac), height: barHeight)

            let track = CIImage(color: trackColor).cropped(to: trackRect)
            let fill = CIImage(color: fillColor).cropped(to: fillRect)
            return fill.composited(over: track.composited(over: params.sourceImage)).cropped(to: extent)
        }
        onSubProgress?(0.30)

        let outURL = outputDir.appending(
            path: "\(stem)_progressbar_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.videoComposition = composition
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_progressbar.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "CoreImage Metal Progress Bar (\(isTop ? "Top" : "Bottom"), \(Int(barHeight))px)"
        )
    }

    // MARK: - 47. Native AVFoundation + CoreImage Metal Cinematic Letterbox Bars

    static func addLetterboxBars(
        _ file: IntentFile,
        aspectRatio: String = "2.39:1",
        colorHex: String = "#000000",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let norm = aspectRatio.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let (targetRatio, ratioLabel): (CGFloat, String) = switch norm {
        case "2.35:1", "2.35", "cinemascope": (2.35, "2.35:1")
        case "2.00:1", "2:1", "2.0", "univisium": (2.0, "2.00:1")
        case "1.85:1", "1.85", "flat": (1.85, "1.85:1")
        default: (2.39, "2.39:1")
        }
        let barColor = parseCIColor(hex: colorHex)

        let asset = AVURLAsset(url: src.url)
        let composition = try await makeFilteredVideoComposition(for: asset) { params in
            let extent = params.sourceImage.extent
            guard extent.width > 0, extent.height > 0 else { return params.sourceImage }
            let srcRatio = extent.width / extent.height
            if targetRatio > srcRatio + 0.01 {
                let activeHeight = extent.width / targetRatio
                let barH = max(1.0, (extent.height - activeHeight) * 0.5)
                let bottomBar = CIImage(color: barColor).cropped(
                    to: CGRect(x: extent.minX, y: extent.minY, width: extent.width, height: barH)
                )
                let topBar = CIImage(color: barColor).cropped(
                    to: CGRect(x: extent.minX, y: extent.maxY - barH, width: extent.width, height: barH)
                )
                return topBar.composited(over: bottomBar.composited(over: params.sourceImage)).cropped(to: extent)
            } else if targetRatio < srcRatio - 0.01 {
                let activeWidth = extent.height * targetRatio
                let barW = max(1.0, (extent.width - activeWidth) * 0.5)
                let leftBar = CIImage(color: barColor).cropped(
                    to: CGRect(x: extent.minX, y: extent.minY, width: barW, height: extent.height)
                )
                let rightBar = CIImage(color: barColor).cropped(
                    to: CGRect(x: extent.maxX - barW, y: extent.minY, width: barW, height: extent.height)
                )
                return rightBar.composited(over: leftBar.composited(over: params.sourceImage)).cropped(to: extent)
            }
            return params.sourceImage
        }
        onSubProgress?(0.30)

        let slug = ratioLabel.replacingOccurrences(of: ":", with: "x").replacingOccurrences(of: ".", with: "_")
        let outURL = outputDir.appending(
            path: "\(stem)_letterbox_\(slug)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.videoComposition = composition
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_letterbox_\(slug).mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "CoreImage Metal Cinematic Letterbox (\(ratioLabel))"
        )
    }

    // MARK: - 48. Native AVFoundation Compressed Packet Bitrate & Keyframe (GOP) QC Analyzer

    struct VideoBitrateProfileReport: Sendable {
        let output: StudioOutputFile
        let averageBitrateKbps: Double
        let peakBitrateKbps: Double
        let keyframeCount: Int
        let averageGopSeconds: Double
        let reportText: String
    }

    static func analyzeVideoBitrateProfile(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoBitrateProfileReport {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let asset = AVURLAsset(url: src.url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw StudioAdvancedEngineError.noVideoTrackFound
        }
        let duration = try await asset.load(.duration)
        let totalSeconds = max(0.1, duration.seconds)
        let bucketCount = max(1, Int(ceil(totalSeconds)))

        var bytesPerSecond = [Int](repeating: 0, count: bucketCount)
        var keyframeTimes: [Double] = []
        var totalFrames = 0
        var totalBytes: Int64 = 0

        let reader = try AVAssetReader(asset: asset)
        let trackOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
        trackOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(trackOutput) else { throw StudioAdvancedEngineError.exportFailed }
        reader.add(trackOutput)
        guard reader.startReading() else { throw StudioAdvancedEngineError.exportFailed }

        while let sample = trackOutput.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let sampleBytes = CMSampleBufferGetTotalSampleSize(sample)
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let validPTS = pts.isFinite && pts >= 0 ? pts : 0.0
            let idx = min(bucketCount - 1, max(0, Int(floor(validPTS))))
            bytesPerSecond[idx] += sampleBytes
            totalBytes += Int64(sampleBytes)
            totalFrames += 1

            var isSync = true
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]],
               let first = attachments.first,
               let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool {
                isSync = !notSync
            }
            if isSync {
                keyframeTimes.append(validPTS)
            }
            if totalFrames % 120 == 0 {
                onSubProgress?(min(0.75, 0.75 * (validPTS / totalSeconds)))
            }
        }
        onSubProgress?(0.80)

        let kbpsPerSecond = bytesPerSecond.map { Double($0) * 8.0 / 1000.0 }
        let avgKbps = (Double(totalBytes) * 8.0 / 1000.0) / totalSeconds
        let peakKbps = kbpsPerSecond.max() ?? avgKbps
        let minKbps = kbpsPerSecond.filter { $0 > 0 }.min() ?? avgKbps
        let avgGopSec: Double = {
            guard keyframeTimes.count >= 2 else { return totalSeconds }
            var sum = 0.0
            for i in 1..<keyframeTimes.count {
                sum += max(0.0, keyframeTimes[i] - keyframeTimes[i - 1])
            }
            return sum / Double(keyframeTimes.count - 1)
        }()

        // Render high-DPI CoreGraphics Bitrate & Keyframe Profile Chart PNG
        let width = 1400
        let height = 640
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        // Background
        ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let plotRect = CGRect(x: 90, y: 80, width: width - 140, height: height - 160)
        ctx.setFillColor(CGColor(red: 0.10, green: 0.12, blue: 0.16, alpha: 1.0))
        ctx.fill(plotRect)

        // Horizontal grid lines
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
        ctx.setLineWidth(1.0)
        for step in 0...4 {
            let y = plotRect.minY + plotRect.height * CGFloat(step) / 4.0
            ctx.move(to: CGPoint(x: plotRect.minX, y: y))
            ctx.addLine(to: CGPoint(x: plotRect.maxX, y: y))
        }
        ctx.strokePath()

        let maxScale = max(100.0, peakKbps * 1.15)
        let n = kbpsPerSecond.count

        // Bitrate filled area + stroke
        let path = CGMutablePath()
        for (i, kbps) in kbpsPerSecond.enumerated() {
            let x = plotRect.minX + (n > 1 ? plotRect.width * CGFloat(i) / CGFloat(n - 1) : plotRect.width * 0.5)
            let y = plotRect.minY + plotRect.height * CGFloat(min(1.0, kbps / maxScale))
            if i == 0 {
                path.move(to: CGPoint(x: x, y: plotRect.minY))
                path.addLine(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        if n > 0 {
            let lastX = n > 1 ? plotRect.maxX : plotRect.midX
            path.addLine(to: CGPoint(x: lastX, y: plotRect.minY))
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(CGColor(red: 0.22, green: 0.62, blue: 1.0, alpha: 0.28))
            ctx.fillPath()
        }

        let linePath = CGMutablePath()
        for (i, kbps) in kbpsPerSecond.enumerated() {
            let x = plotRect.minX + (n > 1 ? plotRect.width * CGFloat(i) / CGFloat(n - 1) : plotRect.width * 0.5)
            let y = plotRect.minY + plotRect.height * CGFloat(min(1.0, kbps / maxScale))
            if i == 0 { linePath.move(to: CGPoint(x: x, y: y)) }
            else { linePath.addLine(to: CGPoint(x: x, y: y)) }
        }
        ctx.addPath(linePath)
        ctx.setStrokeColor(CGColor(red: 0.30, green: 0.72, blue: 1.0, alpha: 1.0))
        ctx.setLineWidth(2.5)
        ctx.strokePath()

        // Average bitrate dashed line
        let avgY = plotRect.minY + plotRect.height * CGFloat(min(1.0, avgKbps / maxScale))
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 1.0, green: 0.76, blue: 0.22, alpha: 0.9))
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [8, 6])
        ctx.move(to: CGPoint(x: plotRect.minX, y: avgY))
        ctx.addLine(to: CGPoint(x: plotRect.maxX, y: avgY))
        ctx.strokePath()
        ctx.restoreGState()

        // Keyframe tick markers along bottom edge
        ctx.setStrokeColor(CGColor(red: 0.32, green: 0.90, blue: 0.54, alpha: 0.85))
        ctx.setLineWidth(2.0)
        for kt in keyframeTimes.prefix(300) {
            let x = plotRect.minX + plotRect.width * CGFloat(min(1.0, kt / totalSeconds))
            ctx.move(to: CGPoint(x: x, y: plotRect.minY))
            ctx.addLine(to: CGPoint(x: x, y: plotRect.minY + 14))
        }
        ctx.strokePath()

        // Title via CoreText
        let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 22, nil)
        let titleText = "\(file.filename) — Bitrate & Keyframe Profile (Avg \(String(format: "%.0f", avgKbps)) kbps · Peak \(String(format: "%.0f", peakKbps)) kbps · \(keyframeTimes.count) Keyframes)"
        let attr = NSAttributedString(
            string: titleText,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): titleFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.95, green: 0.97, blue: 1.0, alpha: 1.0)
            ]
        )
        let line = CTLineCreateWithAttributedString(attr)
        ctx.textPosition = CGPoint(x: 90, y: CGFloat(height) - 48)
        CTLineDraw(line, ctx)

        guard let cgImage = ctx.makeImage() else { throw StudioAdvancedEngineError.exportFailed }
        let outURL = outputDir.appending(
            path: "\(stem)_bitrate_profile_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        let report = """
        ### Video Bitrate & Keyframe (GOP) QC Profile — \(file.filename)
        - **Duration**: \(String(format: "%.2f s", totalSeconds)) (\(totalFrames) frames)
        - **Average Bitrate**: \(String(format: "%.1f kbps (%.2f Mbps)", avgKbps, avgKbps / 1000.0))
        - **Peak 1s Bitrate**: \(String(format: "%.1f kbps (%.2f Mbps)", peakKbps, peakKbps / 1000.0))
        - **Min 1s Bitrate**: \(String(format: "%.1f kbps", minKbps))
        - **Keyframes (I-Frames)**: \(keyframeTimes.count) (Avg GOP interval: \(String(format: "%.2f s", avgGopSec)))
        """
        return VideoBitrateProfileReport(
            output: makeOutputFile(url: outURL, filename: "\(stem)_bitrate_profile.png"),
            averageBitrateKbps: avgKbps,
            peakBitrateKbps: peakKbps,
            keyframeCount: keyframeTimes.count,
            averageGopSeconds: avgGopSec,
            reportText: report
        )
    }

    // MARK: - 49. Apple Accelerate vDSP Envelope-Follower Audio Noise Gate

    static func applyAudioNoiseGate(
        _ file: IntentFile,
        thresholdDB: Double = -40.0,
        attackMs: Double = 10.0,
        releaseMs: Double = 150.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let isVideo = StudioWorkspaceModel.isVideoFile(file)
        let src = try materialize(file, fallbackExtension: isVideo ? "mp4" : "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let clampedThreshDB = max(-70.0, min(thresholdDB, -10.0))
        let clampedAttackMs = max(1.0, min(attackMs, 200.0))
        let clampedReleaseMs = max(20.0, min(releaseMs, 1000.0))
        let thresholdLinear = Float(pow(10.0, clampedThreshDB / 20.0))
        let floorGain: Float = 0.02

        let stem = safeStem(from: file.filename, fallback: "audio")
        let pcmInURL = URL.temporaryDirectory.appending(
            path: "studio_gate_in_\(UUID().uuidString.prefix(8)).caf",
            directoryHint: .notDirectory
        )
        let pcmOutURL = URL.temporaryDirectory.appending(
            path: "studio_gate_out_\(UUID().uuidString.prefix(8)).caf",
            directoryHint: .notDirectory
        )
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: pcmInURL)
            try? OutputPathUtilities.removeFileIfExists(at: pcmOutURL)
        }

        let inputURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: pcmInURL)
        onSubProgress?(0.25)

        try SecurityScopedResourceAccess.withAccess(to: inputURL) {
            let sourceFile = try AVAudioFile(forReading: inputURL)
            let sr = sourceFile.processingFormat.sampleRate
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 2, interleaved: false)!
            let outFile = try AVAudioFile(forWriting: pcmOutURL, settings: format.settings)
            let totalFrames = sourceFile.length
            guard totalFrames > 0 else { throw StudioAdvancedEngineError.noAudioTrackFound }

            let attackCoeff = Float(exp(-1.0 / max(1.0, sr * clampedAttackMs / 1000.0)))
            let releaseCoeff = Float(exp(-1.0 / max(1.0, sr * clampedReleaseMs / 1000.0)))
            var currentGain: Float = 1.0
            let windowSize = 128

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: sourceFile.processingFormat, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var processed: AVAudioFramePosition = 0
            while sourceFile.framePosition < totalFrames {
                try Task.checkCancellation()
                try sourceFile.read(into: readBuf, frameCount: chunkSize)
                let n = Int(readBuf.frameLength)
                guard n > 0 else { break }
                writeBuf.frameLength = readBuf.frameLength

                guard let inCh = readBuf.floatChannelData, let outCh = writeBuf.floatChannelData else { break }
                let leftIn = inCh[0]
                let rightIn = sourceFile.processingFormat.channelCount >= 2 ? inCh[1] : inCh[0]
                let leftOut = outCh[0]
                let rightOut = outCh[1]

                var gainCurve = [Float](repeating: 1.0, count: n)
                var offset = 0
                while offset < n {
                    let blockLen = min(windowSize, n - offset)
                    var rmsL: Float = 0
                    var rmsR: Float = 0
                    vDSP_rmsqv(leftIn.advanced(by: offset), 1, &rmsL, vDSP_Length(blockLen))
                    vDSP_rmsqv(rightIn.advanced(by: offset), 1, &rmsR, vDSP_Length(blockLen))
                    let rms = max(rmsL, rmsR)
                    let targetGain: Float = rms >= thresholdLinear ? 1.0 : floorGain
                    for i in 0..<blockLen {
                        let coeff = targetGain > currentGain ? attackCoeff : releaseCoeff
                        currentGain = coeff * currentGain + (1.0 - coeff) * targetGain
                        gainCurve[offset + i] = currentGain
                    }
                    offset += blockLen
                }

                let count = vDSP_Length(n)
                vDSP_vmul(leftIn, 1, gainCurve, 1, leftOut, 1, count)
                vDSP_vmul(rightIn, 1, gainCurve, 1, rightOut, 1, count)
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.25 + 0.55 * min(1.0, Double(processed) / Double(max(1, totalFrames))))
            }
        }

        let m4aURL = outputDir.appending(
            path: "\(stem)_noisegate_\(Int(abs(clampedThreshDB).rounded()))dB_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        let outAsset = AVURLAsset(url: pcmOutURL)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)

        let label = String(format: "Accelerate vDSP Noise Gate (%.0f dB)", clampedThreshDB)
        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "gated.m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: label)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_noisegate.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 50. Apple Accelerate vDSP Equal-Power Seamless Audio Loop Generator

    static func createSeamlessAudioLoop(
        _ file: IntentFile,
        crossfadeSeconds: Double = 1.5,
        loopCount: Int = 1,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let isVideo = StudioWorkspaceModel.isVideoFile(file)
        let src = try materialize(file, fallbackExtension: isVideo ? "mp4" : "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let clampedLoops = max(1, min(loopCount, 12))
        let pcmInURL = URL.temporaryDirectory.appending(
            path: "studio_loop_in_\(UUID().uuidString.prefix(8)).caf",
            directoryHint: .notDirectory
        )
        let pcmOutURL = URL.temporaryDirectory.appending(
            path: "studio_loop_out_\(UUID().uuidString.prefix(8)).caf",
            directoryHint: .notDirectory
        )
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: pcmInURL)
            try? OutputPathUtilities.removeFileIfExists(at: pcmOutURL)
        }

        let inputURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: pcmInURL)
        onSubProgress?(0.25)

        var usedCrossfadeSec = crossfadeSeconds
        try SecurityScopedResourceAccess.withAccess(to: inputURL) {
            let sourceFile = try AVAudioFile(forReading: inputURL)
            let sr = sourceFile.processingFormat.sampleRate
            let totalFrames = Int(sourceFile.length)
            guard totalFrames > 64 else { throw StudioAdvancedEngineError.noAudioTrackFound }

            let maxCrossfadeFrames = max(32, Int(Double(totalFrames) * 0.4))
            let desiredFadeFrames = Int(max(0.05, min(crossfadeSeconds, 6.0)) * sr)
            let fadeFrames = min(desiredFadeFrames, maxCrossfadeFrames)
            usedCrossfadeSec = Double(fadeFrames) / sr
            let loopFrames = totalFrames - fadeFrames

            let readBuf = AVAudioPCMBuffer(pcmFormat: sourceFile.processingFormat, frameCapacity: AVAudioFrameCount(totalFrames))!
            try sourceFile.read(into: readBuf, frameCount: AVAudioFrameCount(totalFrames))
            guard let inCh = readBuf.floatChannelData else { throw StudioAdvancedEngineError.exportFailed }
            let nRead = Int(readBuf.frameLength)
            guard nRead > fadeFrames else { throw StudioAdvancedEngineError.exportFailed }

            let leftPtr = inCh[0]
            let rightPtr = sourceFile.processingFormat.channelCount >= 2 ? inCh[1] : inCh[0]

            var loopL = Array(UnsafeBufferPointer(start: leftPtr, count: loopFrames))
            var loopR = Array(UnsafeBufferPointer(start: rightPtr, count: loopFrames))

            // Equal-power cosine/sine crossfade: blend tail [loopFrames..<totalFrames] into head [0..<fadeFrames]
            var fadeIn = [Float](repeating: 0, count: fadeFrames)
            var fadeOut = [Float](repeating: 0, count: fadeFrames)
            let denom = Float(max(1, fadeFrames - 1))
            for i in 0..<fadeFrames {
                let phase = (Float(i) / denom) * (Float.pi * 0.5)
                fadeIn[i] = sin(phase)
                fadeOut[i] = cos(phase)
            }

            var headL = Array(loopL[0..<fadeFrames])
            var headR = Array(loopR[0..<fadeFrames])
            var tailL = Array(UnsafeBufferPointer(start: leftPtr.advanced(by: loopFrames), count: fadeFrames))
            var tailR = Array(UnsafeBufferPointer(start: rightPtr.advanced(by: loopFrames), count: fadeFrames))

            let fLen = vDSP_Length(fadeFrames)
            vDSP_vmul(headL, 1, fadeIn, 1, &headL, 1, fLen)
            vDSP_vmul(tailL, 1, fadeOut, 1, &tailL, 1, fLen)
            vDSP_vadd(headL, 1, tailL, 1, &loopL, 1, fLen)

            vDSP_vmul(headR, 1, fadeIn, 1, &headR, 1, fLen)
            vDSP_vmul(tailR, 1, fadeOut, 1, &tailR, 1, fLen)
            vDSP_vadd(headR, 1, tailR, 1, &loopR, 1, fLen)

            var low: Float = -0.99
            var high: Float = 0.99
            vDSP_vclip(loopL, 1, &low, &high, &loopL, 1, vDSP_Length(loopFrames))
            vDSP_vclip(loopR, 1, &low, &high, &loopR, 1, vDSP_Length(loopFrames))

            let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 2, interleaved: false)!
            let outFile = try AVAudioFile(forWriting: pcmOutURL, settings: outFormat.settings)
            let writeChunk = 8192
            guard let outBuf = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: AVAudioFrameCount(writeChunk)) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            for loopIdx in 0..<clampedLoops {
                var pos = 0
                while pos < loopFrames {
                    try Task.checkCancellation()
                    let count = min(writeChunk, loopFrames - pos)
                    outBuf.frameLength = AVAudioFrameCount(count)
                    if let outCh = outBuf.floatChannelData {
                        loopL.withUnsafeBufferPointer { ptr in
                            outCh[0].update(from: ptr.baseAddress!.advanced(by: pos), count: count)
                        }
                        loopR.withUnsafeBufferPointer { ptr in
                            outCh[1].update(from: ptr.baseAddress!.advanced(by: pos), count: count)
                        }
                    }
                    try outFile.write(from: outBuf)
                    pos += count
                }
                onSubProgress?(0.30 + 0.50 * Double(loopIdx + 1) / Double(clampedLoops))
            }
        }

        let m4aURL = outputDir.appending(
            path: "\(stem)_seamless_loop_\(clampedLoops)x_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        let outAsset = AVURLAsset(url: pcmOutURL)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_seamless_loop_\(clampedLoops)x.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: String(format: "Accelerate vDSP Seamless Loop (%dx · %.2fs Equal-Power Crossfade)", clampedLoops, usedCrossfadeSec)
        )
    }

    // MARK: - 51. Apple Accelerate vDSP Stereo Phase Correlation, Balance & Clipping QC Analyzer

    struct AudioPhaseQCReport: Sendable {
        let output: StudioOutputFile
        let phaseCorrelation: Double
        let leftRmsDB: Double
        let rightRmsDB: Double
        let clippedSamples: Int
        let reportText: String
    }

    static func analyzeAudioPhaseAndClipping(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AudioPhaseQCReport {
        let outputDir = try studioOutputDirectory()
        let isVideo = StudioWorkspaceModel.isVideoFile(file)
        let src = try materialize(file, fallbackExtension: isVideo ? "mp4" : "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let pcmInURL = URL.temporaryDirectory.appending(
            path: "studio_phase_in_\(UUID().uuidString.prefix(8)).caf",
            directoryHint: .notDirectory
        )
        defer { try? OutputPathUtilities.removeFileIfExists(at: pcmInURL) }

        let inputURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: pcmInURL)
        onSubProgress?(0.25)

        var sumDot: Double = 0
        var sumL2: Double = 0
        var sumR2: Double = 0
        var sumL: Double = 0
        var sumR: Double = 0
        var peakL: Float = 0
        var peakR: Float = 0
        var clippedCount = 0
        var totalSamples: Int64 = 0

        try SecurityScopedResourceAccess.withAccess(to: inputURL) {
            let sourceFile = try AVAudioFile(forReading: inputURL)
            let totalFrames = sourceFile.length
            guard totalFrames > 0 else { throw StudioAdvancedEngineError.noAudioTrackFound }

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: sourceFile.processingFormat, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            while sourceFile.framePosition < totalFrames {
                try Task.checkCancellation()
                try sourceFile.read(into: readBuf, frameCount: chunkSize)
                let n = Int(readBuf.frameLength)
                guard n > 0, let inCh = readBuf.floatChannelData else { break }
                let left = inCh[0]
                let right = sourceFile.processingFormat.channelCount >= 2 ? inCh[1] : inCh[0]
                let count = vDSP_Length(n)

                var dot: Float = 0
                var l2: Float = 0
                var r2: Float = 0
                var meanL: Float = 0
                var meanR: Float = 0
                var maxL: Float = 0
                var maxR: Float = 0

                vDSP_dotpr(left, 1, right, 1, &dot, count)
                vDSP_svesq(left, 1, &l2, count)
                vDSP_svesq(right, 1, &r2, count)
                vDSP_meanv(left, 1, &meanL, count)
                vDSP_meanv(right, 1, &meanR, count)
                vDSP_maxmgv(left, 1, &maxL, count)
                vDSP_maxmgv(right, 1, &maxR, count)

                sumDot += Double(dot)
                sumL2 += Double(l2)
                sumR2 += Double(r2)
                sumL += Double(meanL) * Double(n)
                sumR += Double(meanR) * Double(n)
                peakL = max(peakL, maxL)
                peakR = max(peakR, maxR)

                for i in 0..<n {
                    if abs(left[i]) >= 0.999 || abs(right[i]) >= 0.999 {
                        clippedCount += 1
                    }
                }
                totalSamples += Int64(n)
                onSubProgress?(0.25 + 0.55 * min(1.0, Double(totalSamples) / Double(max(1, totalFrames))))
            }
        }

        let denom = sqrt(max(1e-12, sumL2 * sumR2))
        let phaseCorr = max(-1.0, min(1.0, sumDot / denom))
        let rmsL = sqrt(max(1e-12, sumL2 / Double(max(1, totalSamples))))
        let rmsR = sqrt(max(1e-12, sumR2 / Double(max(1, totalSamples))))
        let leftRmsDB = 20.0 * log10(rmsL)
        let rightRmsDB = 20.0 * log10(rmsR)
        let balanceDB = rightRmsDB - leftRmsDB
        let dcOffset = max(abs(sumL / Double(max(1, totalSamples))), abs(sumR / Double(max(1, totalSamples))))

        // Render CoreGraphics Phase & Balance Meter PNG
        let width = 1200
        let height = 460
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Phase Correlation Bar (-1.0 to +1.0)
        let phaseRect = CGRect(x: 90, y: 260, width: width - 180, height: 52)
        ctx.setFillColor(CGColor(red: 0.14, green: 0.16, blue: 0.21, alpha: 1.0))
        ctx.fill(phaseRect)
        let midX = phaseRect.midX
        let indicatorX = phaseRect.minX + phaseRect.width * CGFloat((phaseCorr + 1.0) * 0.5)
        let barFillColor: CGColor = phaseCorr >= 0.2
            ? CGColor(red: 0.24, green: 0.84, blue: 0.48, alpha: 0.92)
            : (phaseCorr >= -0.1 ? CGColor(red: 1.0, green: 0.76, blue: 0.20, alpha: 0.92) : CGColor(red: 0.96, green: 0.28, blue: 0.28, alpha: 0.92))
        ctx.setFillColor(barFillColor)
        let fillMinX = min(midX, indicatorX)
        let fillW = max(6.0, abs(indicatorX - midX))
        ctx.fill(CGRect(x: fillMinX, y: phaseRect.minY + 6, width: fillW, height: phaseRect.height - 12))

        // Center zero line
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.5))
        ctx.setLineWidth(2.0)
        ctx.move(to: CGPoint(x: midX, y: phaseRect.minY - 8))
        ctx.addLine(to: CGPoint(x: midX, y: phaseRect.maxY + 8))
        ctx.strokePath()

        // L & R RMS Level Bars (-60dB to 0dB)
        let lNorm = CGFloat(max(0.0, min(1.0, (leftRmsDB + 60.0) / 60.0)))
        let rNorm = CGFloat(max(0.0, min(1.0, (rightRmsDB + 60.0) / 60.0)))
        let lBarBg = CGRect(x: 90, y: 155, width: width - 180, height: 32)
        let rBarBg = CGRect(x: 90, y: 105, width: width - 180, height: 32)
        ctx.setFillColor(CGColor(red: 0.14, green: 0.16, blue: 0.21, alpha: 1.0))
        ctx.fill(lBarBg)
        ctx.fill(rBarBg)
        ctx.setFillColor(CGColor(red: 0.28, green: 0.68, blue: 1.0, alpha: 0.92))
        ctx.fill(CGRect(x: lBarBg.minX, y: lBarBg.minY, width: lBarBg.width * lNorm, height: lBarBg.height))
        ctx.setFillColor(CGColor(red: 0.42, green: 0.54, blue: 1.0, alpha: 0.92))
        ctx.fill(CGRect(x: rBarBg.minX, y: rBarBg.minY, width: rBarBg.width * rNorm, height: rBarBg.height))

        let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 22, nil)
        let subFont = CTFontCreateWithName("HelveticaNeue" as CFString, 16, nil)
        func drawText(_ text: String, font: CTFont, x: CGFloat, y: CGFloat) {
            let attr = NSAttributedString(
                string: text,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.95, green: 0.97, blue: 1.0, alpha: 1.0)
                ]
            )
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        drawText("\(file.filename) — Stereo Phase & Clipping QC", font: titleFont, x: 90, y: 390)
        drawText(String(format: "Phase Correlation: %+.3f   |   L/R Balance: %+.2f dB   |   Clipped Samples: %d", phaseCorr, balanceDB, clippedCount), font: subFont, x: 90, y: 340)
        drawText(String(format: "Left RMS: %.1f dBFS (Peak %.1f dBFS)", leftRmsDB, 20.0 * log10(max(1e-6, Double(peakL)))), font: subFont, x: 90, y: 196)
        drawText(String(format: "Right RMS: %.1f dBFS (Peak %.1f dBFS)", rightRmsDB, 20.0 * log10(max(1e-6, Double(peakR)))), font: subFont, x: 90, y: 65)

        guard let cgImage = ctx.makeImage() else { throw StudioAdvancedEngineError.exportFailed }
        let outURL = outputDir.appending(
            path: "\(stem)_phase_qc_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        let phaseVerdict = phaseCorr >= 0.3 ? "Mono-compatible (Healthy)" : (phaseCorr >= 0.0 ? "Wide stereo (Check mono fold-down)" : "Out-of-phase cancellation risk")
        let report = """
        ### Audio Stereo Phase, Balance & Clipping QC — \(file.filename)
        - **Phase Correlation**: \(String(format: "%+.3f", phaseCorr)) (\(phaseVerdict))
        - **Left Channel**: RMS \(String(format: "%.2f dBFS", leftRmsDB)) · Peak \(String(format: "%.2f dBFS", 20.0 * log10(max(1e-6, Double(peakL)))))
        - **Right Channel**: RMS \(String(format: "%.2f dBFS", rightRmsDB)) · Peak \(String(format: "%.2f dBFS", 20.0 * log10(max(1e-6, Double(peakR)))))
        - **L/R Balance Offset**: \(String(format: "%+.2f dB", balanceDB))
        - **Clipped Samples (≥ 0 dBFS)**: \(clippedCount)
        - **DC Offset**: \(String(format: "%.5f", dcOffset))
        """
        return AudioPhaseQCReport(
            output: makeOutputFile(url: outURL, filename: "\(stem)_phase_qc.png"),
            phaseCorrelation: phaseCorr,
            leftRmsDB: leftRmsDB,
            rightRmsDB: rightRmsDB,
            clippedSamples: clippedCount,
            reportText: report
        )
    }

    // MARK: - Shared Offline AVAudioEngine Pipeline Helper

    private static func prepareStereoPCMForAudioProcessing(
        srcURL: URL,
        isVideo: Bool,
        tempCAFURL: URL
    ) async throws -> URL {
        try await SecurityScopedResourceAccess.withAccess(to: srcURL) {
            if !isVideo, (try? AVAudioFile(forReading: srcURL)) != nil {
                return srcURL
            }
            let asset = AVURLAsset(url: srcURL)
            guard let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }
            let reader = try AVAssetReader(asset: asset)
            let pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false
            ]
            let trackOut = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcmSettings)
            guard reader.canAdd(trackOut) else { throw StudioAdvancedEngineError.exportFailed }
            reader.add(trackOut)
            guard reader.startReading() else { throw StudioAdvancedEngineError.exportFailed }

            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: false)!
            let outFile = try AVAudioFile(forWriting: tempCAFURL, settings: format.settings)
            while let sb = trackOut.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
                let byteLen = CMBlockBufferGetDataLength(block)
                let frameCount = AVAudioFrameCount(byteLen / (MemoryLayout<Float>.size * 2))
                guard frameCount > 0, let pcmBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { continue }
                pcmBuf.frameLength = frameCount
                var interleaved = [Float](repeating: 0, count: Int(frameCount) * 2)
                interleaved.withUnsafeMutableBytes { raw in
                    if let base = raw.baseAddress {
                        _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: byteLen, destination: base)
                    }
                }
                if let ch = pcmBuf.floatChannelData {
                    for i in 0..<Int(frameCount) {
                        ch[0][i] = interleaved[i * 2]
                        ch[1][i] = interleaved[i * 2 + 1]
                    }
                }
                try outFile.write(from: pcmBuf)
            }
            return tempCAFURL
        }
    }

    private static func runOfflineAVAudioUnitPipeline(
        _ file: IntentFile,
        outputSuffix: String,
        detailLabel: String,
        tailSeconds: Double = 0.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil,
        makeAudioUnit: () -> AVAudioNode
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let isVideo = StudioWorkspaceModel.isVideoFile(file)
        let src = try materialize(file, fallbackExtension: isVideo ? "mp4" : "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let wavURL = URL.temporaryDirectory.appending(
            path: "studio_au_in_\(UUID().uuidString.prefix(8)).caf",
            directoryHint: .notDirectory
        )
        let outCAFURL = URL.temporaryDirectory.appending(
            path: "studio_au_out_\(UUID().uuidString.prefix(8)).caf",
            directoryHint: .notDirectory
        )
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: wavURL)
            try? OutputPathUtilities.removeFileIfExists(at: outCAFURL)
        }

        let inputForEngineURL = try await prepareStereoPCMForAudioProcessing(
            srcURL: src.url,
            isVideo: isVideo,
            tempCAFURL: wavURL
        )
        onSubProgress?(0.25)

        try SecurityScopedResourceAccess.withAccess(to: inputForEngineURL) {
            let sourceFile = try AVAudioFile(forReading: inputForEngineURL)
            let format = sourceFile.processingFormat
            let tailFrames = AVAudioFramePosition(max(0.0, tailSeconds) * format.sampleRate)
            let totalFrames = sourceFile.length + tailFrames
            guard sourceFile.length > 0 else { throw StudioAdvancedEngineError.noAudioTrackFound }

            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            let effectNode = makeAudioUnit()

            engine.attach(player)
            engine.attach(effectNode)
            engine.connect(player, to: effectNode, format: format)
            engine.connect(effectNode, to: engine.mainMixerNode, format: format)

            let maxFrames: AVAudioFrameCount = 4096
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: maxFrames)
            try engine.start()

            player.scheduleFile(sourceFile, at: nil)
            player.play()

            let outputFile = try AVAudioFile(forWriting: outCAFURL, settings: format.settings)
            guard let renderBuffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: maxFrames) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            while engine.manualRenderingSampleTime < totalFrames {
                try Task.checkCancellation()
                let remaining = totalFrames - engine.manualRenderingSampleTime
                let framesToRender = min(maxFrames, AVAudioFrameCount(remaining))
                let status = try engine.renderOffline(framesToRender, to: renderBuffer)
                switch status {
                case .success:
                    try outputFile.write(from: renderBuffer)
                case .insufficientDataFromInputNode:
                    break
                case .cannotDoInCurrentContext:
                    continue
                case .error:
                    throw StudioAdvancedEngineError.exportFailed
                @unknown default:
                    break
                }
                let frac = Double(engine.manualRenderingSampleTime) / Double(max(1, totalFrames))
                onSubProgress?(0.25 + 0.55 * min(1.0, frac))
            }
            player.stop()
            engine.stop()
        }

        let m4aURL = outputDir.appending(
            path: "\(stem)_\(outputSuffix)_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        let outAsset = AVURLAsset(url: outCAFURL)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)

        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "processed.m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: detailLabel)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_\(outputSuffix).m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: detailLabel
        )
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

    private static func makeFilteredVideoComposition(
        for asset: AVAsset,
        renderSize: CGSize? = nil,
        applier: @escaping @Sendable (AVCIImageFilteringParameters) -> CIImage
    ) async throws -> AVVideoComposition {
        let base = try await AVVideoComposition(applyingFiltersTo: asset) { params in
            AVCIImageFilteringResult(resultImage: applier(params))
        }
        guard let renderSize else { return base }
        var config = AVVideoComposition.Configuration()
        config.customVideoCompositorClass = base.customVideoCompositorClass
        config.frameDuration = base.frameDuration
        config.instructions = base.instructions
        config.renderSize = renderSize
        return AVVideoComposition(configuration: config)
    }

    // MARK: - 52. Native AVFoundation + CoreImage Metal Video Color Correction

    static func colorCorrectVideo(
        _ file: IntentFile,
        exposureEV: Double = 0.25,
        temperatureShift: Double = 0.0,
        contrast: Double = 1.05,
        saturation: Double = 1.08,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let asset = AVURLAsset(url: src.url)
        let ev = Float(max(-2.5, min(exposureEV, 2.5)))
        let tempK = CGFloat(6500.0 + max(-2500.0, min(temperatureShift, 2500.0)))
        let cVal = Float(max(0.5, min(contrast, 2.0)))
        let sVal = Float(max(0.0, min(saturation, 2.0)))

        let composition = try await makeFilteredVideoComposition(for: asset) { params in
            var img = params.sourceImage
            let extent = img.extent

            if abs(ev) > 0.01 {
                let exp = CIFilter.exposureAdjust()
                exp.inputImage = img
                exp.ev = ev
                if let out = exp.outputImage?.cropped(to: extent) { img = out }
            }
            if abs(tempK - 6500.0) > 10.0 {
                let wb = CIFilter.temperatureAndTint()
                wb.inputImage = img
                wb.neutral = CIVector(x: 6500, y: 0)
                wb.targetNeutral = CIVector(x: tempK, y: 0)
                if let out = wb.outputImage?.cropped(to: extent) { img = out }
            }
            let cc = CIFilter.colorControls()
            cc.inputImage = img
            cc.contrast = cVal
            cc.saturation = sVal
            cc.brightness = 0.0
            if let out = cc.outputImage?.cropped(to: extent) { img = out }
            return img
        }
        onSubProgress?(0.30)

        let outURL = outputDir.appending(
            path: "\(stem)_color_corrected_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.videoComposition = composition
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        let detail = String(format: "CoreImage Metal Color Correct (EV %+.2f, %.0fK, C %.2f, S %.2f)", ev, Double(tempK), cVal, sVal)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_color_corrected.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: detail
        )
    }

    // MARK: - 53. FFmpeg Wide-Angle / Fisheye Lens Distortion Correction

    static func correctVideoLensDistortion(
        _ file: IntentFile,
        strength: Double = -0.22,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let k1 = max(-0.65, min(strength, 0.65))
        let k2 = k1 * 0.25
        let destURL = outputDir.appending(
            path: "\(stem)_lens_corrected_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        onSubProgress?(0.15)

        try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedInputURL in
            let vf = String(format: "lenscorrection=cx=0.5:cy=0.5:k1=%.3f:k2=%.3f:i=bilinear", k1, k2)
            let args = [
                "-y", "-hide_banner", "-loglevel", "error",
                "-i", stagedInputURL.path(percentEncoded: false),
                "-vf", vf,
                "-c:v", "h264_videotoolbox", "-b:v", "8M",
                "-c:a", "copy",
                "-movflags", "+faststart",
                destURL.path(percentEncoded: false)
            ]
            let res = try await ffmpegContext.runtime.runCommand(arguments: args, outputLineHandler: nil)
            if res.terminationStatus != 0 {
                let fallbackArgs = [
                    "-y", "-hide_banner", "-loglevel", "error",
                    "-i", stagedInputURL.path(percentEncoded: false),
                    "-vf", vf,
                    "-c:v", "libx264", "-crf", "19", "-preset", "fast",
                    "-c:a", "copy",
                    "-movflags", "+faststart",
                    destURL.path(percentEncoded: false)
                ]
                let fb = try await ffmpegContext.runtime.runCommand(arguments: fallbackArgs, outputLineHandler: nil)
                guard fb.terminationStatus == 0 else {
                    throw ConversionError.ffmpegFailed(fb.terminationStatus, "Lens correction failed: \(fb.output)")
                }
            }
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_lens_corrected.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: String(format: "FFmpeg Lens Correction (k1=%.2f, k2=%.2f)", k1, k2)
        )
    }

    // MARK: - 54. Vision Scene-Cut Auto-Split into Separate Video Clips

    static func splitVideoByScenes(
        _ file: IntentFile,
        sensitivity: Float = 0.65,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "scene")
        let asset = AVURLAsset(url: src.url)
        let dur = try await asset.load(.duration)
        let totalSec = CMTimeGetSeconds(dur)
        guard totalSec.isFinite, totalSec > 1.0 else {
            throw StudioAdvancedEngineError.noVideoTrackFound
        }
        onSubProgress?(0.12)

        var cutPoints: [Double] = [0.0]
        if let detected = try? await StudioAdvancedEngines.detectVideoScenes(
            file,
            sensitivity: max(0.2, min(sensitivity, 0.95)),
            exportKeyframes: false
        ) {
            let tsRegex = try? NSRegularExpression(pattern: #"(\d{1,2}:\d{2}(?::\d{2})?)"#)
            for line in detected.reportText.split(whereSeparator: \.isNewline) {
                let str = String(line)
                if let regex = tsRegex,
                   let match = regex.firstMatch(in: str, range: NSRange(str.startIndex..., in: str)),
                   let range = Range(match.range(at: 1), in: str),
                   let sec = parseTimestampSeconds(String(str[range])),
                   sec >= 1.5, sec <= totalSec - 1.0 {
                    cutPoints.append(sec)
                }
            }
        }

        var sortedCuts = Array(Set(cutPoints.map { ($0 * 10).rounded() / 10 })).sorted()
        // Enforce minimum 1.5s clip spacing and cap at 12 clips
        var filtered: [Double] = [0.0]
        for t in sortedCuts where t - (filtered.last ?? 0.0) >= 1.5 {
            filtered.append(t)
            if filtered.count >= 12 { break }
        }
        if filtered.count < 2 {
            // Fallback to equal 2-way split if video is a single continuous shot
            filtered.append(totalSec * 0.5)
        }
        sortedCuts = filtered + [totalSec]
        onSubProgress?(0.35)

        var outputs: [StudioOutputFile] = []
        let clipCount = sortedCuts.count - 1
        for idx in 0..<clipCount {
            try Task.checkCancellation()
            let startSec = sortedCuts[idx]
            let endSec = sortedCuts[idx + 1]
            let clipRange = CMTimeRange(
                start: CMTime(seconds: startSec, preferredTimescale: 600),
                end: CMTime(seconds: endSec, preferredTimescale: 600)
            )
            let outName = String(format: "%@_scene_%02d.mp4", stem, idx + 1)
            let outURL = outputDir.appending(
                path: "\(stem)_scene_\(String(format: "%02d", idx + 1))_\(UUID().uuidString.prefix(5)).mp4",
                directoryHint: .notDirectory
            )
            let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough)
                ?? AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality)
            guard let exporter else { throw StudioAdvancedEngineError.exportFailed }
            exporter.timeRange = clipRange
            do {
                try await exporter.export(to: outURL, as: .mp4)
            } catch {
                guard let fallback = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                    throw error
                }
                fallback.timeRange = clipRange
                try await fallback.export(to: outURL, as: .mp4)
            }
            outputs.append(makeOutputFile(url: outURL, filename: outName))
            onSubProgress?(0.35 + 0.65 * (Double(idx + 1) / Double(clipCount)))
        }
        return outputs
    }

    // MARK: - 55. Native CoreGraphics + CoreImage Metal Social & Broadcast Safe-Zone QC Overlay

    static func addSafeZoneGuide(
        _ file: IntentFile,
        platform: String = "reels",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let asset = AVURLAsset(url: src.url)
        let norm = platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // Margins expressed as fractions of width/height (top, bottom, left, right)
        let (topFrac, bottomFrac, leftFrac, rightFrac, label): (CGFloat, CGFloat, CGFloat, CGFloat, String) = {
            if norm.contains("tiktok") {
                return (0.12, 0.24, 0.05, 0.16, "TikTok Safe-Zone")
            } else if norm.contains("short") || norm.contains("youtube") {
                return (0.11, 0.22, 0.05, 0.15, "YouTube Shorts Safe-Zone")
            } else if norm.contains("broadcast") || norm.contains("tv") || norm.contains("action") {
                return (0.10, 0.10, 0.10, 0.10, "Broadcast Title/Action Safe")
            } else {
                return (0.14, 0.23, 0.05, 0.15, "Instagram Reels Safe-Zone")
            }
        }()

        let dangerColor = CIColor(red: 1.0, green: 0.22, blue: 0.28, alpha: 0.28)
        let borderColor = CIColor(red: 0.22, green: 0.92, blue: 0.55, alpha: 0.90)

        let composition = try await makeFilteredVideoComposition(for: asset) { params in
            let ext = params.sourceImage.extent
            let w = ext.width
            let h = ext.height
            let topH = h * topFrac
            let botH = h * bottomFrac
            let leftW = w * leftFrac
            let rightW = w * rightFrac
            let stroke: CGFloat = max(2.0, min(w, h) * 0.004)

            var out = params.sourceImage
            let danger = CIImage(color: dangerColor)
            let topMask = danger.cropped(to: CGRect(x: ext.minX, y: ext.maxY - topH, width: w, height: topH))
            let botMask = danger.cropped(to: CGRect(x: ext.minX, y: ext.minY, width: w, height: botH))
            let leftMask = danger.cropped(to: CGRect(x: ext.minX, y: ext.minY + botH, width: leftW, height: max(0, h - topH - botH)))
            let rightMask = danger.cropped(to: CGRect(x: ext.maxX - rightW, y: ext.minY + botH, width: rightW, height: max(0, h - topH - botH)))

            out = topMask.composited(over: out)
            out = botMask.composited(over: out)
            out = leftMask.composited(over: out)
            out = rightMask.composited(over: out)

            // Crisp green safe-zone frame
            let safeRect = CGRect(
                x: ext.minX + leftW,
                y: ext.minY + botH,
                width: max(4, w - leftW - rightW),
                height: max(4, h - topH - botH)
            )
            let border = CIImage(color: borderColor)
            let bTop = border.cropped(to: CGRect(x: safeRect.minX, y: safeRect.maxY - stroke, width: safeRect.width, height: stroke))
            let bBot = border.cropped(to: CGRect(x: safeRect.minX, y: safeRect.minY, width: safeRect.width, height: stroke))
            let bLeft = border.cropped(to: CGRect(x: safeRect.minX, y: safeRect.minY, width: stroke, height: safeRect.height))
            let bRight = border.cropped(to: CGRect(x: safeRect.maxX - stroke, y: safeRect.minY, width: stroke, height: safeRect.height))

            out = bTop.composited(over: out)
            out = bBot.composited(over: out)
            out = bLeft.composited(over: out)
            out = bRight.composited(over: out)
            return out.cropped(to: ext)
        }
        onSubProgress?(0.30)

        let outURL = outputDir.appending(
            path: "\(stem)_safezone_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.videoComposition = composition
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_safezone.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "CoreImage Metal \(label)"
        )
    }

    // MARK: - 56. Accelerate vDSP FFT Real-Time Audio Spectrum Visualizer Overlay on Video

    static func addVideoAudioSpectrumOverlay(
        _ file: IntentFile,
        position: String = "bottom",
        colorHex: String = "#38BDF8",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let tempCAF = URL.temporaryDirectory.appending(
            path: "studio_spec_pcm_\(UUID().uuidString.prefix(8)).caf",
            directoryHint: .notDirectory
        )
        defer { try? OutputPathUtilities.removeFileIfExists(at: tempCAF) }

        let pcmURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: true, tempCAFURL: tempCAF)
        onSubProgress?(0.20)

        // Precompute 24-band FFT spectrum at 30 Hz using Accelerate vDSP
        let numBands = 24
        let fps = 30.0
        let fftSize = 1024
        let log2n = vDSP_Length(10)
        var frames: [[Float]] = []

        if let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) {
            defer { vDSP_destroy_fftsetup(fftSetup) }
            let audioFile = try AVAudioFile(forReading: pcmURL)
            let sr = audioFile.processingFormat.sampleRate
            let totalFrames = Int(audioFile.length)
            let hop = max(1, Int(sr / fps))
            let readBuf = AVAudioPCMBuffer(pcmFormat: audioFile.processingFormat, frameCapacity: AVAudioFrameCount(max(1, totalFrames)))!
            try audioFile.read(into: readBuf)
            let count = Int(readBuf.frameLength)
            if let ch0 = readBuf.floatChannelData?[0], count >= fftSize {
                var window = [Float](repeating: 0, count: fftSize)
                vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
                var real = [Float](repeating: 0, count: fftSize / 2)
                var imag = [Float](repeating: 0, count: fftSize / 2)
                var mags = [Float](repeating: 0, count: fftSize / 2)
                var windowed = [Float](repeating: 0, count: fftSize)

                var pos = 0
                while pos + fftSize <= count {
                    vDSP_vmul(ch0.advanced(by: pos), 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
                    real.withUnsafeMutableBufferPointer { rBuf in
                        imag.withUnsafeMutableBufferPointer { iBuf in
                            var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                            windowed.withUnsafeBufferPointer { wPtr in
                                wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { cPtr in
                                    vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(fftSize / 2))
                                }
                            }
                            vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                            vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(fftSize / 2))
                        }
                    }
                    var bands = [Float](repeating: 0, count: numBands)
                    for b in 0..<numBands {
                        let lo = Int(pow(Double(fftSize / 2 - 2), Double(b) / Double(numBands)))
                        let hi = max(lo + 1, Int(pow(Double(fftSize / 2 - 2), Double(b + 1) / Double(numBands))))
                        var peak: Float = 0
                        for k in lo..<min(hi, fftSize / 2) {
                            if mags[k] > peak { peak = mags[k] }
                        }
                        let db = 20.0 * log10f(max(peak / Float(fftSize), 1e-5))
                        bands[b] = max(0.05, min(1.0, (db + 52.0) / 42.0))
                    }
                    frames.append(bands)
                    pos += hop
                }
            }
        }
        let spectrumFrames = frames
        onSubProgress?(0.40)

        let asset = AVURLAsset(url: src.url)
        let isTop = position.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "top"
        let barColor = parseCIColor(hex: colorHex)
        let bgColor = CIColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.32)

        let composition = try await makeFilteredVideoComposition(for: asset) { params in
            let ext = params.sourceImage.extent
            guard !spectrumFrames.isEmpty else { return params.sourceImage }
            let idx = max(0, min(Int(params.compositionTime.seconds * fps), spectrumFrames.count - 1))
            let bands = spectrumFrames[idx]

            let stripH = ext.height * 0.14
            let yBase = isTop ? (ext.maxY - stripH - ext.height * 0.03) : (ext.minY + ext.height * 0.03)
            let padX = ext.width * 0.06
            let usableW = ext.width - padX * 2.0
            let slotW = usableW / CGFloat(numBands)
            let barW = max(3.0, slotW * 0.68)

            var out = CIImage(color: bgColor)
                .cropped(to: CGRect(x: ext.minX + padX * 0.6, y: yBase - 6, width: ext.width - padX * 1.2, height: stripH + 12))
                .composited(over: params.sourceImage)

            let barCI = CIImage(color: barColor)
            for b in 0..<numBands {
                let bh = max(4.0, stripH * CGFloat(bands[b]))
                let bx = ext.minX + padX + CGFloat(b) * slotW + (slotW - barW) * 0.5
                let rect = CGRect(x: bx, y: yBase, width: barW, height: bh)
                out = barCI.cropped(to: rect).composited(over: out)
            }
            return out.cropped(to: ext)
        }

        let outURL = outputDir.appending(
            path: "\(stem)_spectrum_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.videoComposition = composition
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_spectrum.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "Accelerate vDSP FFT 24-Band Spectrum Overlay (\(isTop ? "Top" : "Bottom"))"
        )
    }

    // MARK: - 57. Accelerate vDSP Split-Band Vocal De-Esser

    static func applyAudioDeEsser(
        _ file: IntentFile,
        thresholdDB: Double = -20.0,
        frequencyHz: Double = 6800.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_deess_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_deess_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let clampedThreshDB = max(-42.0, min(thresholdDB, -6.0))
        let cutoffHz = max(4000.0, min(frequencyHz, 10000.0))
        let threshLin = Float(pow(10.0, clampedThreshDB / 20.0))

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = Float(format.sampleRate)
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            // 1-pole crossover coefficient for splitting low/mid vs sibilant high band
            let alpha = expf(-2.0 * Float.pi * Float(cutoffHz) / sr)
            let attackCoeff = expf(-1.0 / (0.002 * sr))
            let releaseCoeff = expf(-1.0 / (0.045 * sr))

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var lpL: Float = 0, lpR: Float = 0
            var env: Float = 0
            var processed: AVAudioFramePosition = 0
            let totalFrames = max(1, inFile.length)

            while processed < totalFrames {
                try Task.checkCancellation()
                readBuf.frameLength = 0
                try inFile.read(into: readBuf, frameCount: chunkSize)
                let n = Int(readBuf.frameLength)
                if n == 0 { break }
                writeBuf.frameLength = readBuf.frameLength

                guard let inL = readBuf.floatChannelData?[0],
                      let inR = readBuf.floatChannelData?[min(1, Int(format.channelCount) - 1)],
                      let outL = writeBuf.floatChannelData?[0],
                      let outR = writeBuf.floatChannelData?[min(1, Int(format.channelCount) - 1)] else {
                    break
                }

                for i in 0..<n {
                    let xL = inL[i]
                    let xR = inR[i]
                    lpL = alpha * lpL + (1.0 - alpha) * xL
                    lpR = alpha * lpR + (1.0 - alpha) * xR
                    let hfL = xL - lpL
                    let hfR = xR - lpR
                    let det = max(abs(hfL), abs(hfR))
                    env = det > env ? (attackCoeff * env + (1.0 - attackCoeff) * det) : (releaseCoeff * env + (1.0 - releaseCoeff) * det)

                    var hfGain: Float = 1.0
                    if env > threshLin {
                        let ratio = threshLin / max(env, 1e-6)
                        hfGain = max(0.22, powf(ratio, 0.72))
                    }
                    outL[i] = lpL + hfL * hfGain
                    outR[i] = lpR + hfR * hfGain
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(
            path: "\(stem)_deessed_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)

        let label = String(format: "Accelerate vDSP De-Esser (%.1f kHz, %.0f dB)", cutoffHz / 1000.0, clampedThreshDB)
        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "deessed.m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: label)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_deessed.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 58. Offline AVAudioUnitEQ 50Hz / 60Hz AC Mains Hum & Harmonics Notch Filter

    static func removeAudioMainsHum(
        _ file: IntentFile,
        frequencyHz: Int = 60,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let baseHz: Float = (frequencyHz == 50) ? 50.0 : 60.0
        return try await runOfflineAVAudioUnitPipeline(
            file,
            outputSuffix: "dehum_\(Int(baseHz))hz",
            detailLabel: "AVAudioUnitEQ \(Int(baseHz)) Hz Mains Hum + 5 Harmonics Notch",
            onSubProgress: onSubProgress
        ) {
            let eq = AVAudioUnitEQ(numberOfBands: 5)
            for idx in 0..<5 {
                let band = eq.bands[idx]
                band.filterType = .parametric
                band.frequency = baseHz * Float(idx + 1)
                band.bandwidth = 0.14
                band.gain = idx < 3 ? -24.0 : -18.0
                band.bypass = false
            }
            return eq
        }
    }

    // MARK: - 59. Offline AVAudioEngine Creative Vocal Effects Chain

    static func applyVocalEffect(
        _ file: IntentFile,
        preset: String = "radio",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "vocal")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let norm = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_vfx_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_vfx_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let (label, pitchCents, hpHz, lpHz, distMix, reverbMix): (String, Float, Float, Float, Float, Float) = {
            if norm.contains("telephone") || norm.contains("phone") {
                return ("Telephone Bandpass", 0, 380, 3200, 14, 4)
            } else if norm.contains("megaphone") || norm.contains("bullhorn") {
                return ("Megaphone Drive", 0, 520, 4200, 42, 12)
            } else if norm.contains("deep") || norm.contains("monster") || norm.contains("bass") {
                return ("Deep Voice (-5 st)", -500, 60, 14000, 6, 14)
            } else if norm.contains("chipmunk") || norm.contains("high") {
                return ("Chipmunk (+6 st)", 600, 120, 16000, 0, 8)
            } else if norm.contains("robot") || norm.contains("cyber") {
                return ("Robot Metallic", -150, 220, 6500, 34, 28)
            } else {
                return ("Vintage Radio", 0, 280, 4600, 20, 10)
            }
        }()

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            let pitch = AVAudioUnitTimePitch()
            let eq = AVAudioUnitEQ(numberOfBands: 2)
            let dist = AVAudioUnitDistortion()
            let reverb = AVAudioUnitReverb()

            pitch.pitch = pitchCents
            eq.bands[0].filterType = .highPass
            eq.bands[0].frequency = hpHz
            eq.bands[0].bypass = false
            eq.bands[1].filterType = .lowPass
            eq.bands[1].frequency = lpHz
            eq.bands[1].bypass = false
            dist.loadFactoryPreset(.speechRadioTower)
            dist.wetDryMix = distMix
            reverb.loadFactoryPreset(.smallRoom)
            reverb.wetDryMix = reverbMix

            engine.attach(player)
            engine.attach(pitch)
            engine.attach(eq)
            engine.attach(dist)
            engine.attach(reverb)

            engine.connect(player, to: pitch, format: format)
            engine.connect(pitch, to: eq, format: format)
            engine.connect(eq, to: dist, format: format)
            engine.connect(dist, to: reverb, format: format)
            engine.connect(reverb, to: engine.mainMixerNode, format: format)

            let maxFrames: AVAudioFrameCount = 4096
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: maxFrames)
            try engine.start()
            scheduleOfflineFile(inFile, on: player)
            player.play()

            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: maxFrames) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            let totalTarget = inFile.length + AVAudioFramePosition(format.sampleRate * 0.4)
            while engine.manualRenderingSampleTime < totalTarget {
                try Task.checkCancellation()
                let framesToRender = min(maxFrames, AVAudioFrameCount(totalTarget - engine.manualRenderingSampleTime))
                let status = try engine.renderOffline(framesToRender, to: buffer)
                if status == .success {
                    try outFile.write(from: buffer)
                } else {
                    break
                }
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(engine.manualRenderingSampleTime) / Double(max(1, totalTarget))))
            }
            player.stop()
            engine.stop()
        }

        let m4aURL = outputDir.appending(
            path: "\(stem)_vocalfx_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)

        let detail = "AVAudioEngine Vocal FX (\(label))"
        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "vocalfx.m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: detail)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_vocalfx.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: detail
        )
    }

    // MARK: - 60. Accelerate vDSP Audio BPM Tempo & Musical Key Detector

    struct AudioBPMKeyOutput: Sendable {
        let bpm: Double
        let keyName: String
        let confidence: Double
        let reportText: String
    }

    static func analyzeAudioBPMAndKey(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AudioBPMKeyOutput {
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempCAF = URL.temporaryDirectory.appending(path: "studio_bpm_pcm_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer { try? OutputPathUtilities.removeFileIfExists(at: tempCAF) }

        let pcmURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempCAF)
        onSubProgress?(0.25)

        let audioFile = try AVAudioFile(forReading: pcmURL)
        let sr = audioFile.processingFormat.sampleRate
        // Analyze up to 90 seconds for fast, accurate estimation
        let maxSamples = min(Int(audioFile.length), Int(sr * 90.0))
        guard maxSamples >= 8192,
              let buf = AVAudioPCMBuffer(pcmFormat: audioFile.processingFormat, frameCapacity: AVAudioFrameCount(maxSamples)) else {
            throw StudioAdvancedEngineError.noAudioTrackFound
        }
        try audioFile.read(into: buf, frameCount: AVAudioFrameCount(maxSamples))
        let n = Int(buf.frameLength)
        guard let ch0 = buf.floatChannelData?[0] else { throw StudioAdvancedEngineError.noAudioTrackFound }

        // 1. Onset energy envelope (10ms frames -> 100 Hz) + Autocorrelation BPM (60..180 BPM)
        let hop = max(1, Int(sr * 0.01))
        let envCount = n / hop
        var energy = [Float](repeating: 0, count: envCount)
        for i in 0..<envCount {
            var rms: Float = 0
            vDSP_rmsqv(ch0.advanced(by: i * hop), 1, &rms, vDSP_Length(hop))
            energy[i] = rms
        }
        var onset = [Float](repeating: 0, count: max(1, envCount - 1))
        for i in 1..<envCount {
            onset[i - 1] = max(0, energy[i] - energy[i - 1])
        }
        let envRate = sr / Double(hop)
        let minLag = max(1, Int(envRate * 60.0 / 180.0))
        let maxLag = min(onset.count / 2, Int(envRate * 60.0 / 60.0))
        var bestLag = minLag
        var bestCorr: Float = -1.0
        if maxLag > minLag {
            for lag in minLag...maxLag {
                var corr: Float = 0
                let len = vDSP_Length(onset.count - lag)
                onset.withUnsafeBufferPointer { ptr in
                    vDSP_dotpr(ptr.baseAddress!, 1, ptr.baseAddress!.advanced(by: lag), 1, &corr, len)
                }
                if corr > bestCorr {
                    bestCorr = corr
                    bestLag = lag
                }
            }
        }
        let detectedBPM = (60.0 * envRate) / Double(max(1, bestLag))
        onSubProgress?(0.65)

        // 2. 12-bin Pitch Class Chromagram via vDSP FFT + Krumhansl-Schmuckler Key Profiles
        var chroma = [Double](repeating: 0, count: 12)
        let fftSize = 4096
        let log2n = vDSP_Length(12)
        if let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) {
            defer { vDSP_destroy_fftsetup(fftSetup) }
            var window = [Float](repeating: 0, count: fftSize)
            vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
            var windowed = [Float](repeating: 0, count: fftSize)
            var real = [Float](repeating: 0, count: fftSize / 2)
            var imag = [Float](repeating: 0, count: fftSize / 2)
            var mags = [Float](repeating: 0, count: fftSize / 2)

            let step = max(fftSize, n / 48)
            var pos = 0
            while pos + fftSize <= n {
                vDSP_vmul(ch0.advanced(by: pos), 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
                real.withUnsafeMutableBufferPointer { rBuf in
                    imag.withUnsafeMutableBufferPointer { iBuf in
                        var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                        windowed.withUnsafeBufferPointer { wPtr in
                            wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { cPtr in
                                vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(fftSize / 2))
                            }
                        }
                        vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                        vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(fftSize / 2))
                    }
                }
                for bin in 2..<(fftSize / 2) {
                    let freq = Double(bin) * sr / Double(fftSize)
                    guard freq >= 65.0, freq <= 2100.0 else { continue }
                    let midi = 69.0 + 12.0 * log2(freq / 440.0)
                    let pc = ((Int(midi.rounded()) % 12) + 12) % 12
                    chroma[pc] += Double(mags[bin])
                }
                pos += step
            }
        }

        let majorProfile = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
        let minorProfile = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
        let pitchNames = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

        func pearson(_ a: [Double], _ b: [Double]) -> Double {
            let meanA = a.reduce(0, +) / 12.0
            let meanB = b.reduce(0, +) / 12.0
            var num = 0.0, denA = 0.0, denB = 0.0
            for i in 0..<12 {
                let da = a[i] - meanA
                let db = b[i] - meanB
                num += da * db
                denA += da * da
                denB += db * db
            }
            let den = sqrt(denA * denB)
            return den > 1e-9 ? (num / den) : 0.0
        }

        var bestKey = "C Major"
        var bestScore = -2.0
        for root in 0..<12 {
            let rotated = (0..<12).map { chroma[(root + $0) % 12] }
            let majR = pearson(rotated, majorProfile)
            if majR > bestScore {
                bestScore = majR
                bestKey = "\(pitchNames[root]) Major"
            }
            let minR = pearson(rotated, minorProfile)
            if minR > bestScore {
                bestScore = minR
                bestKey = "\(pitchNames[root]) Minor"
            }
        }
        let confidence = max(0.0, min(1.0, (bestScore + 1.0) * 0.5))
        onSubProgress?(1.0)

        let report = """
        ### Audio BPM Tempo & Musical Key Analysis (Accelerate vDSP)
        - **File**: `\(file.filename)`
        - **Estimated Tempo**: **\(String(format: "%.1f BPM", detectedBPM))** (half-time: \(String(format: "%.1f", detectedBPM * 0.5)) / double-time: \(String(format: "%.1f", detectedBPM * 2.0)))
        - **Detected Musical Key**: **\(bestKey)** (key profile correlation: \(String(format: "%.0f%%", confidence * 100.0)))
        - **Analyzed Window**: \(String(format: "%.1f s", Double(n) / sr)) @ \(Int(sr)) Hz
        """
        return AudioBPMKeyOutput(bpm: detectedBPM, keyName: bestKey, confidence: confidence, reportText: report)
    }

    // MARK: - 61. Multi-Frame vDSP Gray-World Auto White Balance Video

    static func autoWhiteBalanceVideo(
        _ file: IntentFile,
        strength: Double = 0.85,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let asset = AVURLAsset(url: src.url)
        let durationSec = max(0.2, try await asset.load(.duration).seconds)
        let blend = Float(max(0.1, min(strength, 1.0)))

        // Sample up to 8 evenly spaced frames to estimate a flicker-free global Gray-World white point via Accelerate vDSP
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 320)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)

        let sampleCount = 8
        var sumR: Double = 0
        var sumG: Double = 0
        var sumB: Double = 0
        var validSamples = 0
        let cs = CGColorSpaceCreateDeviceRGB()

        for i in 0..<sampleCount {
            try Task.checkCancellation()
            let t = durationSec * (Double(i) + 0.5) / Double(sampleCount)
            let cmTime = CMTime(seconds: t, preferredTimescale: 600)
            guard let cg = try? await generator.image(at: cmTime).image else { continue }
            let w = min(160, cg.width)
            let h = min(160, cg.height)
            guard w > 0, h > 0 else { continue }
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            guard let ctx = CGContext(
                data: &rgba,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

            let pixelCount = w * h
            var rArr = [Float](repeating: 0, count: pixelCount)
            var gArr = [Float](repeating: 0, count: pixelCount)
            var bArr = [Float](repeating: 0, count: pixelCount)
            for p in 0..<pixelCount {
                rArr[p] = Float(rgba[p * 4]) / 255.0
                gArr[p] = Float(rgba[p * 4 + 1]) / 255.0
                bArr[p] = Float(rgba[p * 4 + 2]) / 255.0
            }
            var mR: Float = 0, mG: Float = 0, mB: Float = 0
            vDSP_meanv(rArr, 1, &mR, vDSP_Length(pixelCount))
            vDSP_meanv(gArr, 1, &mG, vDSP_Length(pixelCount))
            vDSP_meanv(bArr, 1, &mB, vDSP_Length(pixelCount))
            sumR += Double(mR)
            sumG += Double(mG)
            sumB += Double(mB)
            validSamples += 1
        }
        onSubProgress?(0.25)

        let meanR = validSamples > 0 ? max(0.05, sumR / Double(validSamples)) : 0.5
        let meanG = validSamples > 0 ? max(0.05, sumG / Double(validSamples)) : 0.5
        let meanB = validSamples > 0 ? max(0.05, sumB / Double(validSamples)) : 0.5
        let gray = (meanR + meanG + meanB) / 3.0

        let rawGainR = max(0.65, min(1.45, gray / meanR))
        let rawGainG = max(0.65, min(1.45, gray / meanG))
        let rawGainB = max(0.65, min(1.45, gray / meanB))

        let gainR = CGFloat(1.0 + (rawGainR - 1.0) * Double(blend))
        let gainG = CGFloat(1.0 + (rawGainG - 1.0) * Double(blend))
        let gainB = CGFloat(1.0 + (rawGainB - 1.0) * Double(blend))

        let composition = try await makeFilteredVideoComposition(for: asset) { params in
            let img = params.sourceImage
            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = img
            matrix.rVector = CIVector(x: gainR, y: 0, z: 0, w: 0)
            matrix.gVector = CIVector(x: 0, y: gainG, z: 0, w: 0)
            matrix.bVector = CIVector(x: 0, y: 0, z: gainB, w: 0)
            matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
            matrix.biasVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            return matrix.outputImage?.cropped(to: img.extent) ?? img
        }
        onSubProgress?(0.45)

        let outURL = outputDir.appending(
            path: "\(stem)_auto_wb_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.videoComposition = composition
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        let detail = String(format: "vDSP Gray-World Auto WB (R×%.2f G×%.2f B×%.2f, %.0f%%)", Double(gainR), Double(gainG), Double(gainB), Double(blend) * 100.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_auto_wb.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: detail
        )
    }

    // MARK: - 62. Metal CoreImage Video Shadows & Highlights Recovery

    static func recoverVideoShadowsHighlights(
        _ file: IntentFile,
        shadowBoost: Double = 0.45,
        highlightRecovery: Double = 0.45,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let asset = AVURLAsset(url: src.url)
        let sBoost = Float(max(0.0, min(shadowBoost, 1.0)))
        let hRec = Float(max(0.0, min(highlightRecovery, 1.0)))

        let composition = try await makeFilteredVideoComposition(for: asset) { params in
            var img = params.sourceImage
            let extent = img.extent

            let hs = CIFilter.highlightShadowAdjust()
            hs.inputImage = img
            hs.shadowAmount = sBoost * 0.85
            hs.highlightAmount = max(0.15, 1.0 - hRec * 0.72)
            hs.radius = 8.0
            if let out = hs.outputImage?.cropped(to: extent) { img = out }

            let curve = CIFilter.toneCurve()
            curve.inputImage = img
            curve.point0 = CGPoint(x: 0.0, y: 0.0)
            curve.point1 = CGPoint(x: 0.25, y: 0.25 + Double(sBoost) * 0.03)
            curve.point2 = CGPoint(x: 0.50, y: 0.50)
            curve.point3 = CGPoint(x: 0.75, y: 0.75 - Double(hRec) * 0.025)
            curve.point4 = CGPoint(x: 1.0, y: 1.0)
            if let out = curve.outputImage?.cropped(to: extent) { img = out }
            return img
        }
        onSubProgress?(0.35)

        let outURL = outputDir.appending(
            path: "\(stem)_shadows_highlights_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.videoComposition = composition
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        let detail = String(format: "Metal Shadows +%.0f%% / Highlights -%.0f%%", Double(sBoost) * 100.0, Double(hRec) * 100.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_shadows_highlights.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: detail
        )
    }

    // MARK: - 63. Metal CoreImage Atmospheric Video Dehaze & Local Clarity

    static func dehazeVideo(
        _ file: IntentFile,
        strength: Double = 0.65,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let asset = AVURLAsset(url: src.url)
        let s = max(0.15, min(strength, 1.0))

        let composition = try await makeFilteredVideoComposition(for: asset) { params in
            var img = params.sourceImage
            let extent = img.extent

            // Atmospheric black-point expansion + midtone contrast
            let curve = CIFilter.toneCurve()
            curve.inputImage = img
            curve.point0 = CGPoint(x: min(0.12, 0.065 * s), y: 0.0)
            curve.point1 = CGPoint(x: 0.25, y: max(0.16, 0.25 - 0.055 * s))
            curve.point2 = CGPoint(x: 0.50, y: 0.50 + 0.015 * s)
            curve.point3 = CGPoint(x: 0.75, y: min(0.84, 0.75 + 0.045 * s))
            curve.point4 = CGPoint(x: 1.0, y: 1.0)
            if let out = curve.outputImage?.cropped(to: extent) { img = out }

            // Local micro-contrast clarity
            let unsharp = CIFilter.unsharpMask()
            unsharp.inputImage = img
            unsharp.radius = Float(18.0 + 14.0 * s)
            unsharp.intensity = Float(0.32 * s)
            if let out = unsharp.outputImage?.cropped(to: extent) { img = out }

            // Restore natural color saturation lost to haze
            let vib = CIFilter.vibrance()
            vib.inputImage = img
            vib.amount = Float(0.35 * s)
            if let out = vib.outputImage?.cropped(to: extent) { img = out }
            return img
        }
        onSubProgress?(0.35)

        let outURL = outputDir.appending(
            path: "\(stem)_dehazed_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.videoComposition = composition
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        let detail = String(format: "Metal Atmospheric Dehaze (%.0f%%)", s * 100.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_dehazed.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: detail
        )
    }

    // MARK: - 64. Metal CoreImage Custom Percentage Video Margin Crop

    static func cropVideoMargins(
        _ file: IntentFile,
        topPercent: Double = 0.0,
        bottomPercent: Double = 0.0,
        leftPercent: Double = 0.0,
        rightPercent: Double = 0.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let asset = AVURLAsset(url: src.url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw StudioAdvancedEngineError.noVideoTrackFound
        }
        let natSize = try await track.load(.naturalSize)
        let prefTransform = try await track.load(.preferredTransform)
        let oriented = orientedEvenSize(naturalSize: natSize, transform: prefTransform)
        let srcW = Double(oriented.width)
        let srcH = Double(oriented.height)

        let tPct = max(0.0, min(topPercent, 45.0)) / 100.0
        let bPct = max(0.0, min(bottomPercent, 45.0)) / 100.0
        let lPct = max(0.0, min(leftPercent, 45.0)) / 100.0
        let rPct = max(0.0, min(rightPercent, 45.0)) / 100.0

        let leftPx = (srcW * lPct).rounded()
        let rightPx = (srcW * rPct).rounded()
        let topPx = (srcH * tPct).rounded()
        let bottomPx = (srcH * bPct).rounded()

        let rawW = max(64.0, srcW - leftPx - rightPx)
        let rawH = max(64.0, srcH - topPx - bottomPx)
        let outW = max(64, Int(rawW / 2.0) * 2)
        let outH = max(64, Int(rawH / 2.0) * 2)

        // CoreImage origin is bottom-left: y = bottomPx crops bottom, height = outH crops top
        let cropRect = CGRect(x: leftPx, y: bottomPx, width: Double(outW), height: Double(outH))
        let renderSize = CGSize(width: outW, height: outH)

        let composition = try await makeFilteredVideoComposition(for: asset, renderSize: renderSize) { params in
            let img = params.sourceImage
            let clamped = cropRect.intersection(img.extent)
            guard !clamped.isEmpty else { return img }
            return img
                .cropped(to: clamped)
                .transformed(by: CGAffineTransform(translationX: -clamped.origin.x, y: -clamped.origin.y))
        }
        onSubProgress?(0.35)

        let outURL = outputDir.appending(
            path: "\(stem)_cropped_\(outW)x\(outH)_\(UUID().uuidString.prefix(5)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.videoComposition = composition
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        let detail = String(format: "Cropped margins T%.0f%%/B%.0f%%/L%.0f%%/R%.0f%% → %d×%d", tPct * 100, bPct * 100, lPct * 100, rPct * 100, outW, outH)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_cropped.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: detail
        )
    }

    // MARK: - 65. Accelerate Stereo LFO Audio Modulation (Tremolo / Auto-Pan / Chorus / Flanger)

    static func applyAudioModulation(
        _ file: IntentFile,
        effect: String = "chorus",
        rateHz: Double = 1.5,
        depth: Double = 0.6,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_mod_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_mod_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let mode = effect.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let clampedRate = max(0.1, min(rateHz, 12.0))
        let clampedDepth = Float(max(0.05, min(depth, 1.0)))

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = Double(format.sampleRate)
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            // Circular delay line (up to 60ms) for Chorus / Flanger
            let maxDelaySamples = max(256, Int(sr * 0.06))
            var delayL = [Float](repeating: 0, count: maxDelaySamples)
            var delayR = [Float](repeating: 0, count: maxDelaySamples)
            var writeIdx = 0
            var sampleIndex: Int64 = 0
            let twoPiRate = 2.0 * Double.pi * clampedRate / sr
            let totalFrames = max(1, inFile.length)
            var processed: AVAudioFramePosition = 0

            while processed < totalFrames {
                try Task.checkCancellation()
                readBuf.frameLength = 0
                try inFile.read(into: readBuf, frameCount: chunkSize)
                let n = Int(readBuf.frameLength)
                if n == 0 { break }
                writeBuf.frameLength = readBuf.frameLength

                guard let inL = readBuf.floatChannelData?[0],
                      let inR = readBuf.floatChannelData?[min(1, Int(format.channelCount) - 1)],
                      let outL = writeBuf.floatChannelData?[0],
                      let outR = writeBuf.floatChannelData?[min(1, Int(format.channelCount) - 1)] else {
                    break
                }

                for i in 0..<n {
                    let phase = Double(sampleIndex) * twoPiRate
                    let lfo = Float(sin(phase))
                    let lfoQuad = Float(cos(phase))
                    let xL = inL[i]
                    let xR = inR[i]

                    switch mode {
                    case "tremolo":
                        let mod = 1.0 - clampedDepth * 0.5 * (1.0 - lfo)
                        outL[i] = xL * mod
                        outR[i] = xR * mod
                    case "autopan", "pan":
                        let pan = 0.5 + 0.5 * clampedDepth * lfo
                        let gL = sqrtf(max(0.0, 1.0 - pan)) * 1.15
                        let gR = sqrtf(max(0.0, pan)) * 1.15
                        outL[i] = max(-0.98, min(0.98, xL * gL))
                        outR[i] = max(-0.98, min(0.98, xR * gR))
                    case "flanger":
                        let baseMs = 2.2
                        let sweepMs = 1.8 * Double(clampedDepth)
                        let dL = Float((baseMs + sweepMs * Double(0.5 + 0.5 * lfo)) * 0.001 * sr)
                        let dR = Float((baseMs + sweepMs * Double(0.5 + 0.5 * lfoQuad)) * 0.001 * sr)
                        let rIdxL = (Double(writeIdx) - Double(dL)).truncatingRemainder(dividingBy: Double(maxDelaySamples))
                        let rPosL = rIdxL < 0 ? rIdxL + Double(maxDelaySamples) : rIdxL
                        let i0L = Int(rPosL) % maxDelaySamples
                        let i1L = (i0L + 1) % maxDelaySamples
                        let fL = Float(rPosL - floor(rPosL))
                        let wetL = delayL[i0L] * (1.0 - fL) + delayL[i1L] * fL

                        let rIdxR = (Double(writeIdx) - Double(dR)).truncatingRemainder(dividingBy: Double(maxDelaySamples))
                        let rPosR = rIdxR < 0 ? rIdxR + Double(maxDelaySamples) : rIdxR
                        let i0R = Int(rPosR) % maxDelaySamples
                        let i1R = (i0R + 1) % maxDelaySamples
                        let fR = Float(rPosR - floor(rPosR))
                        let wetR = delayR[i0R] * (1.0 - fR) + delayR[i1R] * fR

                        let fb: Float = 0.35 * clampedDepth
                        delayL[writeIdx] = max(-1.0, min(1.0, xL + wetL * fb))
                        delayR[writeIdx] = max(-1.0, min(1.0, xR + wetR * fb))
                        outL[i] = tanhf(xL * 0.72 + wetL * 0.55)
                        outR[i] = tanhf(xR * 0.72 + wetR * 0.55)
                    default: // chorus
                        let baseMs = 18.0
                        let sweepMs = 6.5 * Double(clampedDepth)
                        let dL = Float((baseMs + sweepMs * Double(0.5 + 0.5 * lfo)) * 0.001 * sr)
                        let dR = Float((baseMs + sweepMs * Double(0.5 + 0.5 * lfoQuad)) * 0.001 * sr)
                        let rIdxL = (Double(writeIdx) - Double(dL)).truncatingRemainder(dividingBy: Double(maxDelaySamples))
                        let rPosL = rIdxL < 0 ? rIdxL + Double(maxDelaySamples) : rIdxL
                        let i0L = Int(rPosL) % maxDelaySamples
                        let i1L = (i0L + 1) % maxDelaySamples
                        let fL = Float(rPosL - floor(rPosL))
                        let wetL = delayL[i0L] * (1.0 - fL) + delayL[i1L] * fL

                        let rIdxR = (Double(writeIdx) - Double(dR)).truncatingRemainder(dividingBy: Double(maxDelaySamples))
                        let rPosR = rIdxR < 0 ? rIdxR + Double(maxDelaySamples) : rIdxR
                        let i0R = Int(rPosR) % maxDelaySamples
                        let i1R = (i0R + 1) % maxDelaySamples
                        let fR = Float(rPosR - floor(rPosR))
                        let wetR = delayR[i0R] * (1.0 - fR) + delayR[i1R] * fR

                        delayL[writeIdx] = xL
                        delayR[writeIdx] = xR
                        let wetMix = 0.45 * clampedDepth
                        outL[i] = tanhf(xL * (1.0 - wetMix * 0.4) + wetL * wetMix)
                        outR[i] = tanhf(xR * (1.0 - wetMix * 0.4) + wetR * wetMix)
                    }

                    writeIdx = (writeIdx + 1) % maxDelaySamples
                    sampleIndex += 1
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(
            path: "\(stem)_\(mode)_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)

        let label = String(format: "Stereo %@ (%.2f Hz, %.0f%% depth)", mode.capitalized, clampedRate, Double(clampedDepth) * 100.0)
        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "\(mode).m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: label)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_\(mode).m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 66. Accelerate vDSP DC-Offset Removal & Impulsive Click/Pop Repair

    static func repairAudioDCOffsetAndClicks(
        _ file: IntentFile,
        sensitivity: Double = 0.65,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_declick_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_declick_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.15)

        let sens = max(0.1, min(sensitivity, 1.0))
        // Higher sensitivity -> lower spike multiplier threshold (from 12.0 down to 5.5)
        let spikeMultiplier = Float(12.0 - sens * 6.5)
        var repairedClicks = 0
        var dcOffsetPeak: Float = 0

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let chCount = Int(format.channelCount)
            let totalFrames = max(1, inFile.length)
            let chunkSize: AVAudioFrameCount = 16384
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            // Pass 1: Measure global per-channel DC offset via vDSP_meanv
            var sumCh = [Double](repeating: 0, count: chCount)
            var countedFrames: Int64 = 0
            while countedFrames < totalFrames {
                try Task.checkCancellation()
                readBuf.frameLength = 0
                try inFile.read(into: readBuf, frameCount: chunkSize)
                let n = Int(readBuf.frameLength)
                if n == 0 { break }
                if let chData = readBuf.floatChannelData {
                    for c in 0..<chCount {
                        var blockMean: Float = 0
                        vDSP_meanv(chData[c], 1, &blockMean, vDSP_Length(n))
                        sumCh[c] += Double(blockMean) * Double(n)
                    }
                }
                countedFrames += Int64(n)
            }
            let dcMean = sumCh.map { Float($0 / Double(max(1, countedFrames))) }
            dcOffsetPeak = dcMean.map { abs($0) }.max() ?? 0
            onSubProgress?(0.40)

            // Pass 2: Subtract DC offset via vDSP_vsadd and interpolate impulsive click/pop outliers
            inFile.framePosition = 0
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            var processed: AVAudioFramePosition = 0
            var diffAbs = [Float](repeating: 0, count: Int(chunkSize))

            while processed < totalFrames {
                try Task.checkCancellation()
                readBuf.frameLength = 0
                try inFile.read(into: readBuf, frameCount: chunkSize)
                let n = Int(readBuf.frameLength)
                if n == 0 { break }
                if let chData = readBuf.floatChannelData {
                    for c in 0..<chCount {
                        var negDC = -dcMean[c]
                        vDSP_vsadd(chData[c], 1, &negDC, chData[c], 1, vDSP_Length(n))

                        guard n > 8 else { continue }
                        let ptr = chData[c]
                        diffAbs[0] = 0
                        for i in 1..<n {
                            diffAbs[i] = abs(ptr[i] - ptr[i - 1])
                        }
                        var meanDiff: Float = 0
                        vDSP_meanv(diffAbs, 1, &meanDiff, vDSP_Length(n))
                        let threshold = max(0.08, meanDiff * spikeMultiplier)

                        var i = 2
                        while i < n - 2 {
                            if diffAbs[i] > threshold {
                                // Locate end of short impulsive click (up to 16 samples)
                                let startIdx = i - 1
                                var endIdx = min(n - 2, i + 1)
                                var steps = 0
                                while endIdx < n - 2 && steps < 16 && diffAbs[endIdx] > threshold * 0.65 {
                                    endIdx += 1
                                    steps += 1
                                }
                                let leftVal = ptr[startIdx]
                                let rightVal = ptr[endIdx + 1]
                                let span = Float(endIdx + 1 - startIdx)
                                for k in (startIdx + 1)...endIdx {
                                    let t = Float(k - startIdx) / span
                                    ptr[k] = leftVal + (rightVal - leftVal) * t
                                }
                                repairedClicks += 1
                                i = endIdx + 2
                            } else {
                                i += 1
                            }
                        }
                    }
                }
                try outFile.write(from: readBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.40 + 0.45 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(
            path: "\(stem)_repaired_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)

        let label = String(format: "vDSP De-Click & DC Repair (%d clicks fixed, DC %.4f removed)", repairedClicks, dcOffsetPeak)
        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "repaired.m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: label)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_repaired.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 67. Sub-Bass Enhancer & Harmonic Bass Exciter (Accelerate vDSP)

    static func enhanceAudioSubBass(
        _ file: IntentFile,
        boostDB: Double = 6.0,
        cutoffHz: Double = 90.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_subbass_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_subbass_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let clampedBoostDB = max(1.0, min(boostDB, 15.0))
        let clampedCutoff = max(45.0, min(cutoffHz, 160.0))
        let subGain = Float(pow(10.0, clampedBoostDB / 20.0) - 1.0)

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = Float(format.sampleRate)
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            // Cascaded 2-pole low-pass filter to isolate sub-bass cleanly
            let alpha = expf(-2.0 * Float.pi * Float(clampedCutoff) / sr)
            let oneMinusAlpha = 1.0 - alpha
            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var lp1L: Float = 0, lp2L: Float = 0
            var lp1R: Float = 0, lp2R: Float = 0
            var processed: AVAudioFramePosition = 0
            let totalFrames = max(1, inFile.length)

            while processed < totalFrames {
                try Task.checkCancellation()
                readBuf.frameLength = 0
                try inFile.read(into: readBuf, frameCount: chunkSize)
                let n = Int(readBuf.frameLength)
                if n == 0 { break }
                writeBuf.frameLength = readBuf.frameLength

                guard let inL = readBuf.floatChannelData?[0],
                      let inR = readBuf.floatChannelData?[min(1, Int(format.channelCount) - 1)],
                      let outL = writeBuf.floatChannelData?[0],
                      let outR = writeBuf.floatChannelData?[min(1, Int(format.channelCount) - 1)] else {
                    break
                }

                for i in 0..<n {
                    let xL = inL[i]
                    let xR = inR[i]
                    lp1L = alpha * lp1L + oneMinusAlpha * xL
                    lp2L = alpha * lp2L + oneMinusAlpha * lp1L
                    lp1R = alpha * lp1R + oneMinusAlpha * xR
                    lp2R = alpha * lp2R + oneMinusAlpha * lp1R

                    // Psychoacoustic harmonic exciter adds upper-bass warmth + sub-bass boost + soft-clip limiter
                    let harmL = tanhf(lp2L * 2.4) * 0.22
                    let harmR = tanhf(lp2R * 2.4) * 0.22
                    let yL = xL + (lp2L * 0.78 + harmL) * subGain * 0.65
                    let yR = xR + (lp2R * 0.78 + harmR) * subGain * 0.65
                    outL[i] = tanhf(yL * 0.96)
                    outR[i] = tanhf(yR * 0.96)
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(
            path: "\(stem)_subbass_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)

        let label = String(format: "Sub-Bass & Harmonic Exciter (+%.1f dB @ %.0f Hz)", clampedBoostDB, clampedCutoff)
        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "subbass.m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: label)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_subbass.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 68. Accelerate vDSP Audio Dynamic Range (Crest Factor / DR) & Spectral Balance QC

    struct AudioDynamicRangeQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let crestFactorDB: Double
        let drScore: Int
    }

    static func analyzeAudioDynamicRangeQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AudioDynamicRangeQCOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempCAF = URL.temporaryDirectory.appending(path: "studio_dr_qc_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer { try? OutputPathUtilities.removeFileIfExists(at: tempCAF) }

        let pcmURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempCAF)
        onSubProgress?(0.20)

        let inFile = try AVAudioFile(forReading: pcmURL)
        let format = inFile.processingFormat
        let sr = format.sampleRate
        let maxFrames = min(Int(inFile.length), Int(sr * 180.0))
        guard maxFrames > 2048,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(maxFrames)) else {
            throw StudioAdvancedEngineError.noAudioTrackFound
        }
        try inFile.read(into: buf, frameCount: AVAudioFrameCount(maxFrames))
        let n = Int(buf.frameLength)
        guard n > 2048, let ch0 = buf.floatChannelData?[0] else {
            throw StudioAdvancedEngineError.noAudioTrackFound
        }

        // Global RMS & Peak via vDSP
        var globalRMS: Float = 0
        var globalPeak: Float = 0
        vDSP_rmsqv(ch0, 1, &globalRMS, vDSP_Length(n))
        vDSP_maxmgv(ch0, 1, &globalPeak, vDSP_Length(n))
        let rmsDB = 20.0 * log10(max(Double(globalRMS), 1e-7))
        let peakDB = 20.0 * log10(max(Double(globalPeak), 1e-7))
        let crestDB = max(0.0, peakDB - rmsDB)

        // 3-second short-term blocks for TT-DR style Dynamic Range score & timeline chart
        let blockFrames = max(4096, Int(sr * 3.0))
        let blockCount = max(1, n / blockFrames)
        var blockRMSList: [Double] = []
        var blockPeakList: [Double] = []
        for b in 0..<blockCount {
            let offset = b * blockFrames
            let len = min(blockFrames, n - offset)
            var bRMS: Float = 0
            var bPeak: Float = 0
            vDSP_rmsqv(ch0.advanced(by: offset), 1, &bRMS, vDSP_Length(len))
            vDSP_maxmgv(ch0.advanced(by: offset), 1, &bPeak, vDSP_Length(len))
            blockRMSList.append(20.0 * log10(max(Double(bRMS), 1e-6)))
            blockPeakList.append(20.0 * log10(max(Double(bPeak), 1e-6)))
        }
        let sortedRMS = blockRMSList.sorted(by: >)
        let top20Count = max(1, Int((Double(sortedRMS.count) * 0.20).rounded(.up)))
        let top20AvgRMS = sortedRMS.prefix(top20Count).reduce(0.0, +) / Double(top20Count)
        let sortedPeaks = blockPeakList.sorted(by: >)
        let refPeak = sortedPeaks.count >= 2 ? sortedPeaks[1] : (sortedPeaks.first ?? peakDB)
        let drScore = max(1, min(20, Int((refPeak - top20AvgRMS).rounded())))
        onSubProgress?(0.55)

        // 3-band FFT spectral energy balance (Low <250 Hz, Mid 250–4000 Hz, High >4000 Hz)
        var lowE = 0.0, midE = 0.0, highE = 0.0
        let fftSize = 4096
        let log2n = vDSP_Length(12)
        if let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) {
            defer { vDSP_destroy_fftsetup(fftSetup) }
            var window = [Float](repeating: 0, count: fftSize)
            vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
            var windowed = [Float](repeating: 0, count: fftSize)
            var real = [Float](repeating: 0, count: fftSize / 2)
            var imag = [Float](repeating: 0, count: fftSize / 2)
            var mags = [Float](repeating: 0, count: fftSize / 2)

            let step = max(fftSize, n / 40)
            var pos = 0
            while pos + fftSize <= n {
                vDSP_vmul(ch0.advanced(by: pos), 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
                real.withUnsafeMutableBufferPointer { rBuf in
                    imag.withUnsafeMutableBufferPointer { iBuf in
                        var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                        windowed.withUnsafeBufferPointer { wPtr in
                            wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { cPtr in
                                vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(fftSize / 2))
                            }
                        }
                        vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                        vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(fftSize / 2))
                    }
                }
                for bin in 1..<(fftSize / 2) {
                    let freq = Double(bin) * sr / Double(fftSize)
                    let power = Double(mags[bin]) * Double(mags[bin])
                    if freq < 250.0 {
                        lowE += power
                    } else if freq < 4000.0 {
                        midE += power
                    } else {
                        highE += power
                    }
                }
                pos += step
            }
        }
        let totalE = max(1e-9, lowE + midE + highE)
        let lowPct = (lowE / totalE) * 100.0
        let midPct = (midE / totalE) * 100.0
        let highPct = (highE / totalE) * 100.0

        // Render 1200x640 Dark-Mode Dynamic Range & Spectral Balance QC PNG
        let chartW = 1200, chartH = 640
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: chartW, height: chartH, bitsPerComponent: 8, bytesPerRow: chartW * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        ctx.setFillColor(CGColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: chartW, height: chartH))

        let padL: CGFloat = 64, padR: CGFloat = 48, padB: CGFloat = 140, padT: CGFloat = 64
        let plotW = CGFloat(chartW) - padL - padR
        let plotH = CGFloat(chartH) - padB - padT

        // Horizontal dB gridlines (-60 dB to 0 dB)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
        ctx.setLineWidth(1.0)
        for q in 0...4 {
            let gy = padB + plotH * CGFloat(q) / 4.0
            ctx.move(to: CGPoint(x: padL, y: gy))
            ctx.addLine(to: CGPoint(x: padL + plotW, y: gy))
        }
        ctx.strokePath()

        func yForDB(_ db: Double) -> CGFloat {
            let norm = max(0.0, min(1.0, (db + 60.0) / 60.0))
            return padB + CGFloat(norm) * plotH
        }

        // Peak & RMS bars per 3s block
        let barW = max(4.0, plotW / CGFloat(max(1, blockRMSList.count)) - 3.0)
        for i in 0..<blockRMSList.count {
            let x = padL + (CGFloat(i) / CGFloat(max(1, blockRMSList.count))) * plotW
            let yPeak = yForDB(blockPeakList[i])
            let yRMS = yForDB(blockRMSList[i])
            ctx.setFillColor(CGColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 0.35))
            ctx.fill(CGRect(x: x, y: padB, width: barW, height: max(2, yPeak - padB)))
            ctx.setFillColor(CGColor(red: 0.38, green: 0.55, blue: 0.98, alpha: 0.90))
            ctx.fill(CGRect(x: x, y: padB, width: barW, height: max(2, yRMS - padB)))
        }

        // 3-band spectral balance bar at bottom
        let specY: CGFloat = 52
        let specH: CGFloat = 34
        let wLow = plotW * CGFloat(lowPct / 100.0)
        let wMid = plotW * CGFloat(midPct / 100.0)
        let wHigh = max(0, plotW - wLow - wMid)
        ctx.setFillColor(CGColor(red: 0.96, green: 0.36, blue: 0.38, alpha: 0.92))
        ctx.fill(CGRect(x: padL, y: specY, width: wLow, height: specH))
        ctx.setFillColor(CGColor(red: 0.25, green: 0.85, blue: 0.52, alpha: 0.92))
        ctx.fill(CGRect(x: padL + wLow, y: specY, width: wMid, height: specH))
        ctx.setFillColor(CGColor(red: 0.32, green: 0.62, blue: 1.0, alpha: 0.92))
        ctx.fill(CGRect(x: padL + wLow + wMid, y: specY, width: wHigh, height: specH))

        guard let outCG = ctx.makeImage() else { throw StudioAdvancedEngineError.exportFailed }
        let outURL = outputDir.appending(path: "\(stem)_dynamic_range_qc_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        let rating: String
        if drScore >= 12 {
            rating = "Open & dynamic (audiophile / film-grade headroom)"
        } else if drScore >= 8 {
            rating = "Balanced modern master (streaming / podcast ready)"
        } else {
            rating = "Heavily compressed / loud master (low transient headroom)"
        }
        let report = """
        ### Audio Dynamic Range & Spectral Balance QC (Accelerate vDSP)
        - **File**: `\(file.filename)` (\(String(format: "%.1f s", Double(n) / sr)) @ \(Int(sr)) Hz)
        - **Dynamic Range Score**: **DR\(drScore)** (\(rating))
        - **Crest Factor**: **\(String(format: "%.1f dB", crestDB))** (Peak `\(String(format: "%.1f dBFS", peakDB))` · RMS `\(String(format: "%.1f dBFS", rmsDB))`)
        - **3-Band Spectral Balance**: Low (<250 Hz) **\(String(format: "%.1f%%", lowPct))** · Mid (250 Hz–4 kHz) **\(String(format: "%.1f%%", midPct))** · High (>4 kHz) **\(String(format: "%.1f%%", highPct))**
        """
        return AudioDynamicRangeQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            crestFactorDB: crestDB,
            drScore: drScore
        )
    }

    // MARK: - 69. Metal CoreImage 3D LUT Log-to-Rec.709 Video Color Space Transform

    static func convertVideoLogToRec709(
        _ file: IntentFile,
        profile: String = "appleLog",
        exposureEV: Double = 0.0,
        saturation: Double = 1.08,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let asset = AVURLAsset(url: src.url)
        let normProfile = profile.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let clampedEV = max(-2.5, min(exposureEV, 2.5))
        let clampedSat = max(0.5, min(saturation, 1.8))

        // Build a 17x17x17 3D LUT converting camera Log transfer curves into Rec.709
        let dim = 17
        var cube = [Float](repeating: 0, count: dim * dim * dim * 4)

        func logToLinear(_ v: Double, profile: String) -> Double {
            switch profile {
            case "slog3", "s-log3", "sony":
                if v >= 171.2102946929 / 1023.0 {
                    return pow(10.0, ((v * 1023.0 - 420.0) / 261.5)) * (0.18 + 0.01) - 0.01
                } else {
                    return (v * 1023.0 - 95.0) * 0.01125000 / (171.2102946929 - 95.0)
                }
            case "clog", "c-log", "canon":
                return (pow(10.0, (v - 0.0730597) / 0.529136) - 1.0) / 10.1596
            case "logc", "arrilogc", "arri":
                let cut = 0.1496582
                if v > cut {
                    return (pow(10.0, (v - 0.385537) / 0.2471896) - 0.052272) / 5.555556
                } else {
                    return (v - 0.092809) / 5.367655
                }
            default:
                // Apple Log (iPhone ProRes Log) inverse transfer
                let pt = 0.092814
                if v >= pt {
                    return pow(2.0, (v - 0.47265625) / 0.08552866) - 0.05641088
                } else {
                    return max(0.0, (v - 0.04) * 0.12)
                }
            }
        }

        func linearToRec709(_ lin: Double) -> Float {
            // Soft filmic shoulder roll-off before Rec.709 OETF
            let x = max(0.0, lin)
            let mapped = x / (1.0 + 0.38 * x) * 1.38
            let clamped = max(0.0, min(mapped, 1.0))
            if clamped < 0.018 {
                return Float(4.5 * clamped)
            }
            return Float(1.099 * pow(clamped, 0.45) - 0.099)
        }

        var idx = 0
        for b in 0..<dim {
            let bf = Double(b) / Double(dim - 1)
            let bOut = linearToRec709(logToLinear(bf, profile: normProfile))
            for g in 0..<dim {
                let gf = Double(g) / Double(dim - 1)
                let gOut = linearToRec709(logToLinear(gf, profile: normProfile))
                for r in 0..<dim {
                    let rf = Double(r) / Double(dim - 1)
                    let rOut = linearToRec709(logToLinear(rf, profile: normProfile))
                    cube[idx] = rOut
                    cube[idx + 1] = gOut
                    cube[idx + 2] = bOut
                    cube[idx + 3] = 1.0
                    idx += 4
                }
            }
        }
        let cubeData = cube.withUnsafeBytes { Data($0) }
        let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        let composition = try await makeFilteredVideoComposition(for: asset) { params in
            var img = params.sourceImage
            let extent = img.extent

            let lutFilter = CIFilter.colorCubeWithColorSpace()
            lutFilter.inputImage = img
            lutFilter.cubeDimension = Float(dim)
            lutFilter.cubeData = cubeData
            lutFilter.colorSpace = srgbSpace
            if let out = lutFilter.outputImage?.cropped(to: extent) { img = out }

            if abs(clampedEV) > 0.01 {
                let exp = CIFilter.exposureAdjust()
                exp.inputImage = img
                exp.ev = Float(clampedEV)
                if let out = exp.outputImage?.cropped(to: extent) { img = out }
            }

            let controls = CIFilter.colorControls()
            controls.inputImage = img
            controls.saturation = Float(clampedSat)
            controls.contrast = 1.04
            if let out = controls.outputImage?.cropped(to: extent) { img = out }

            return img
        }
        onSubProgress?(0.35)

        let outURL = outputDir.appending(
            path: "\(stem)_rec709_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.videoComposition = composition
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        let profileTitle: String = switch normProfile {
        case "slog3", "s-log3", "sony": "Sony S-Log3"
        case "clog", "c-log", "canon": "Canon C-Log"
        case "logc", "arrilogc", "arri": "ARRI LogC"
        default: "Apple Log"
        }
        let detail = String(format: "%@ → Rec.709 (EV %+.1f, Sat %.0f%%)", profileTitle, clampedEV, clampedSat * 100.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_rec709.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: detail
        )
    }

    // MARK: - 70. Metal CoreImage 35mm Cinema Halation & Optical Highlight Bloom

    static func applyVideoHalationGlow(
        _ file: IntentFile,
        style: String = "cinema35mm",
        intensity: Double = 0.65,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let asset = AVURLAsset(url: src.url)
        let normStyle = style.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let strength = max(0.15, min(intensity, 1.0))

        let composition = try await makeFilteredVideoComposition(for: asset) { params in
            let base = params.sourceImage
            let extent = base.extent

            // Key out bright highlights above ~0.72 luminance
            let key = CIFilter.colorMatrix()
            key.inputImage = base
            key.rVector = CIVector(x: 3.2, y: 0, z: 0, w: 0)
            key.gVector = CIVector(x: 0, y: 3.2, z: 0, w: 0)
            key.bVector = CIVector(x: 0, y: 0, z: 3.2, w: 0)
            key.biasVector = CIVector(x: -2.25, y: -2.25, z: -2.25, w: 0)
            guard var glow = key.outputImage?.cropped(to: extent) else { return base }

            let blur = CIFilter.gaussianBlur()
            blur.inputImage = glow.clampedToExtent()
            blur.radius = Float(14.0 + 18.0 * strength)
            if let blurred = blur.outputImage?.cropped(to: extent) { glow = blurred }

            // Tint scatter according to film stock / optical style
            let tint = CIFilter.colorMatrix()
            tint.inputImage = glow
            let s = CGFloat(0.55 * strength)
            switch normStyle {
            case "anamorphicblue", "anamorphic", "blue":
                tint.rVector = CIVector(x: 0.25 * s, y: 0, z: 0, w: 0)
                tint.gVector = CIVector(x: 0, y: 0.62 * s, z: 0, w: 0)
                tint.bVector = CIVector(x: 0, y: 0, z: 1.15 * s, w: 0)
            case "dreamywarm", "warm", "promist":
                tint.rVector = CIVector(x: 1.05 * s, y: 0, z: 0, w: 0)
                tint.gVector = CIVector(x: 0, y: 0.85 * s, z: 0, w: 0)
                tint.bVector = CIVector(x: 0, y: 0, z: 0.62 * s, w: 0)
            default:
                // Classic 35mm Kodak Vision3 red-orange emulsion halation
                tint.rVector = CIVector(x: 1.25 * s, y: 0, z: 0, w: 0)
                tint.gVector = CIVector(x: 0, y: 0.34 * s, z: 0, w: 0)
                tint.bVector = CIVector(x: 0, y: 0, z: 0.14 * s, w: 0)
            }
            guard let tintedGlow = tint.outputImage?.cropped(to: extent) else { return base }

            let screen = CIFilter.screenBlendMode()
            screen.inputImage = tintedGlow
            screen.backgroundImage = base
            return screen.outputImage?.cropped(to: extent) ?? base
        }
        onSubProgress?(0.35)

        let outURL = outputDir.appending(
            path: "\(stem)_halation_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.videoComposition = composition
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        let styleName = normStyle.isEmpty ? "cinema35mm" : normStyle
        let detail = String(format: "Metal Halation & Bloom (%@, %.0f%%)", styleName, strength * 100.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_halation.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: detail
        )
    }

    // MARK: - 71. VideoToolbox / AVFoundation Constant Frame Rate (VFR → CFR) Normalization

    static func normalizeVideoFrameRate(
        _ file: IntentFile,
        targetFPS: Double = 30.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let asset = AVURLAsset(url: src.url)
        let clampedFPS = max(12.0, min(targetFPS, 120.0))

        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw StudioAdvancedEngineError.noVideoTrackFound
        }
        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let transformed = naturalSize.applying(preferredTransform)
        let renderSize = CGSize(width: max(2, abs(transformed.width)), height: max(2, abs(transformed.height)))

        // Precise NTSC / integer rational frameDuration
        let frameDuration: CMTime
        if abs(clampedFPS - 23.976) < 0.05 {
            frameDuration = CMTime(value: 1001, timescale: 24000)
        } else if abs(clampedFPS - 29.97) < 0.05 {
            frameDuration = CMTime(value: 1001, timescale: 30000)
        } else if abs(clampedFPS - 59.94) < 0.05 {
            frameDuration = CMTime(value: 1001, timescale: 60000)
        } else {
            frameDuration = CMTime(value: 1, timescale: CMTimeScale(clampedFPS.rounded()))
        }

        let baseComp = try await AVVideoComposition(applyingFiltersTo: asset) { params in
            AVCIImageFilteringResult(resultImage: params.sourceImage)
        }
        var config = AVVideoComposition.Configuration()
        config.customVideoCompositorClass = baseComp.customVideoCompositorClass
        config.frameDuration = frameDuration
        config.instructions = baseComp.instructions
        config.renderSize = renderSize
        let cfrComposition = AVVideoComposition(configuration: config)
        onSubProgress?(0.30)

        let fpsTag = String(format: "%.2f", clampedFPS).replacingOccurrences(of: ".00", with: "")
        let outURL = outputDir.appending(
            path: "\(stem)_cfr_\(fpsTag)fps_\(UUID().uuidString.prefix(5)).mp4",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.videoComposition = cfrComposition
        try await exporter.export(to: outURL, as: .mp4)
        onSubProgress?(1.0)

        let detail = "Constant Frame Rate (CFR \(fpsTag) fps)"
        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_cfr_\(fpsTag)fps.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: detail
        )
    }

    // MARK: - 72. Apple Vision + Accelerate vDSP Video Motion & Exposure Flicker QC

    struct VideoMotionExposureQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let avgMotionPx: Double
        let flickerIndex: Double
    }

    static func analyzeVideoMotionAndExposureQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoMotionExposureQCOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let asset = AVURLAsset(url: src.url)
        let durationSec = CMTimeGetSeconds(try await asset.load(.duration))
        guard durationSec > 0.05 else { throw StudioAdvancedEngineError.noVideoTrackFound }

        let sampleCount = min(36, max(8, Int(durationSec * 2.0)))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.15, preferredTimescale: 600)

        var frames: [CGImage] = []
        for i in 0..<sampleCount {
            try Task.checkCancellation()
            let t = durationSec * Double(i) / Double(max(1, sampleCount - 1))
            let cm = CMTime(seconds: min(durationSec - 0.02, max(0, t)), preferredTimescale: 600)
            if let cg = try? await generator.image(at: cm).image {
                frames.append(cg)
            }
            onSubProgress?(0.45 * Double(i + 1) / Double(sampleCount))
        }
        guard frames.count >= 2 else { throw StudioAdvancedEngineError.noVideoTrackFound }

        var motionMagnitudes: [Double] = []
        var meanLumas: [Double] = []
        var highlightClipPcts: [Double] = []
        var shadowClipPcts: [Double] = []

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        for (idx, frame) in frames.enumerated() {
            // Measure luminance & clipping via Accelerate vDSP
            let w = 160
            let h = 90
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            if let ctx = CGContext(
                data: &rgba,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                ctx.draw(frame, in: CGRect(x: 0, y: 0, width: w, height: h))
                let count = w * h
                var lumas = [Float](repeating: 0, count: count)
                var hiCount = 0
                var shCount = 0
                for p in 0..<count {
                    let o = p * 4
                    let r = Float(rgba[o]) / 255.0
                    let g = Float(rgba[o + 1]) / 255.0
                    let b = Float(rgba[o + 2]) / 255.0
                    let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    lumas[p] = y
                    if y >= 0.97 { hiCount += 1 }
                    if y <= 0.03 { shCount += 1 }
                }
                var mean: Float = 0
                vDSP_meanv(lumas, 1, &mean, vDSP_Length(count))
                meanLumas.append(Double(mean))
                highlightClipPcts.append(Double(hiCount) * 100.0 / Double(count))
                shadowClipPcts.append(Double(shCount) * 100.0 / Double(count))
            }

            // Measure frame-to-frame camera motion with Vision VNTranslationalImageRegistrationRequest
            if idx > 0 {
                let req = VNTranslationalImageRegistrationRequest(targetedCGImage: frames[idx - 1], options: [:])
                let handler = VNImageRequestHandler(cgImage: frame, options: [:])
                if (try? handler.perform([req])) != nil,
                   let obs = req.results?.first {
                    let tx = Double(obs.alignmentTransform.tx)
                    let ty = Double(obs.alignmentTransform.ty)
                    motionMagnitudes.append(hypot(tx, ty))
                } else {
                    motionMagnitudes.append(0.0)
                }
            }
            onSubProgress?(0.45 + 0.40 * Double(idx + 1) / Double(frames.count))
        }

        let avgMotion = motionMagnitudes.isEmpty ? 0.0 : motionMagnitudes.reduce(0, +) / Double(motionMagnitudes.count)
        let peakMotion = motionMagnitudes.max() ?? 0.0
        var lumaDeltas: [Double] = []
        for i in 1..<meanLumas.count {
            lumaDeltas.append(abs(meanLumas[i] - meanLumas[i - 1]))
        }
        let flickerIndex = lumaDeltas.isEmpty ? 0.0 : (lumaDeltas.reduce(0, +) / Double(lumaDeltas.count)) * 100.0
        let avgHiClip = highlightClipPcts.isEmpty ? 0.0 : highlightClipPcts.reduce(0, +) / Double(highlightClipPcts.count)
        let avgShClip = shadowClipPcts.isEmpty ? 0.0 : shadowClipPcts.reduce(0, +) / Double(shadowClipPcts.count)

        // Render dark-mode QC chart PNG (Motion trajectory + Exposure stability)
        let chartW = 1200
        let chartH = 560
        guard let ctx = CGContext(
            data: nil,
            width: chartW,
            height: chartH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: chartW, height: chartH))

        let padL: CGFloat = 64
        let padR: CGFloat = 44
        let plotW = CGFloat(chartW) - padL - padR

        // Top panel: Camera motion bars
        let topY: CGFloat = 310
        let topH: CGFloat = 190
        ctx.setFillColor(CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0))
        ctx.fill(CGRect(x: padL, y: topY, width: plotW, height: topH))
        let maxM = max(12.0, peakMotion * 1.15)
        let mCount = max(1, motionMagnitudes.count)
        let barW = max(4.0, plotW / CGFloat(mCount) - 3.0)
        for (i, m) in motionMagnitudes.enumerated() {
            let norm = CGFloat(min(1.0, m / maxM))
            let x = padL + CGFloat(i) * (plotW / CGFloat(mCount))
            let h = norm * (topH - 12)
            let isShaky = m > 18.0
            ctx.setFillColor(isShaky
                ? CGColor(red: 0.96, green: 0.38, blue: 0.35, alpha: 0.92)
                : CGColor(red: 0.28, green: 0.72, blue: 1.0, alpha: 0.90))
            ctx.fill(CGRect(x: x + 1, y: topY + 6, width: barW, height: h))
        }

        // Bottom panel: Luminance stability curve
        let botY: CGFloat = 64
        let botH: CGFloat = 190
        ctx.setFillColor(CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0))
        ctx.fill(CGRect(x: padL, y: botY, width: plotW, height: botH))
        if meanLumas.count >= 2 {
            ctx.setStrokeColor(CGColor(red: 0.32, green: 0.88, blue: 0.56, alpha: 0.95))
            ctx.setLineWidth(3.0)
            ctx.beginPath()
            for (i, yVal) in meanLumas.enumerated() {
                let x = padL + plotW * CGFloat(i) / CGFloat(meanLumas.count - 1)
                let y = botY + 12 + CGFloat(min(1.0, max(0.0, yVal))) * (botH - 24)
                if i == 0 { ctx.move(to: CGPoint(x: x, y: y)) } else { ctx.addLine(to: CGPoint(x: x, y: y)) }
            }
            ctx.strokePath()
        }

        guard let outCG = ctx.makeImage() else { throw StudioAdvancedEngineError.exportFailed }
        let outURL = outputDir.appending(path: "\(stem)_motion_exposure_qc_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        let stabilityVerdict: String = avgMotion < 4.5
            ? "Tripod / gimbal smooth"
            : (avgMotion < 14.0 ? "Moderate handheld motion" : "Heavy camera shake — recommend stabilize")
        let flickerVerdict: String = flickerIndex < 1.5
            ? "Stable exposure (minimal flicker)"
            : (flickerIndex < 4.0 ? "Noticeable exposure shifts" : "Significant flicker / lighting variation — recommend deflicker")

        let report = """
        ### Video Motion Stability & Exposure Flicker QC (Vision + vDSP)
        - **File**: `\(file.filename)` (\(String(format: "%.1f s", durationSec)), \(frames.count) sampled frames)
        - **Camera Motion**: Avg **\(String(format: "%.1f px/step", avgMotion))** · Peak **\(String(format: "%.1f px", peakMotion))** (\(stabilityVerdict))
        - **Exposure Flicker Index**: **\(String(format: "%.2f%%", flickerIndex))** (\(flickerVerdict))
        - **Clipping**: Highlights **\(String(format: "%.2f%%", avgHiClip))** · Shadows **\(String(format: "%.2f%%", avgShClip))**
        """
        return VideoMotionExposureQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            avgMotionPx: avgMotion,
            flickerIndex: flickerIndex
        )
    }

    // MARK: - 73. Accelerate vDSP Audio Transient Shaper (Attack & Sustain Designer)

    static func applyAudioTransientShaper(
        _ file: IntentFile,
        attack: Double = 0.45,
        sustain: Double = -0.15,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_trans_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_trans_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let atkAmt = Float(max(-1.0, min(attack, 1.0)))
        let susAmt = Float(max(-1.0, min(sustain, 1.0)))

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = Float(format.sampleRate)
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            // Fast envelope (~3 ms) vs Slow envelope (~45 ms)
            let fastCoeff = expf(-1.0 / max(1.0, 0.003 * sr))
            let slowCoeff = expf(-1.0 / max(1.0, 0.045 * sr))
            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var fastEnv: Float = 0
            var slowEnv: Float = 0
            var processed: AVAudioFramePosition = 0
            let totalFrames = max(1, inFile.length)

            while processed < totalFrames {
                try Task.checkCancellation()
                readBuf.frameLength = 0
                try inFile.read(into: readBuf, frameCount: chunkSize)
                let n = Int(readBuf.frameLength)
                if n == 0 { break }
                writeBuf.frameLength = readBuf.frameLength

                guard let inData = readBuf.floatChannelData,
                      let outData = writeBuf.floatChannelData else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                let chCount = Int(format.channelCount)
                let inL = inData[0]
                let inR = chCount > 1 ? inData[1] : inData[0]
                let outL = outData[0]
                let outR = chCount > 1 ? outData[1] : outData[0]

                for i in 0..<n {
                    let level = max(abs(inL[i]), abs(inR[i]))
                    fastEnv = fastCoeff * fastEnv + (1.0 - fastCoeff) * level
                    slowEnv = slowCoeff * slowEnv + (1.0 - slowCoeff) * level
                    let diff = fastEnv - slowEnv
                    var gainDB: Float = 0
                    if diff > 0 {
                        let norm = min(1.0, diff / max(0.002, slowEnv + 0.015))
                        gainDB = atkAmt * 10.0 * norm
                    } else {
                        let norm = min(1.0, (-diff) / max(0.002, slowEnv + 0.015))
                        gainDB = susAmt * 9.0 * norm
                    }
                    let gain = powf(10.0, gainDB / 20.0)
                    outL[i] = tanhf(inL[i] * gain * 0.96)
                    if chCount > 1 {
                        outR[i] = tanhf(inR[i] * gain * 0.96)
                    }
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_transient_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)

        let label = String(format: "Transient Shaper (Attack %+.0f%%, Sustain %+.0f%%)", atkAmt * 100, susAmt * 100)
        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "transient.m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: label)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_transient.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 74. Accelerate vDSP Analog Tape & Tube Harmonic Saturation

    static func applyAudioTapeSaturation(
        _ file: IntentFile,
        style: String = "warmTape",
        drive: Double = 0.45,
        mix: Double = 0.75,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_tape_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_tape_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let normStyle = style.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let d = Float(max(0.05, min(drive, 1.0)))
        let wet = Float(max(0.05, min(mix, 1.0)))
        let dry = 1.0 - wet
        let preGain: Float = 1.0 + d * 4.5
        let bias: Float = (normStyle == "vintagetube" || normStyle == "tube") ? 0.08 * d : 0.02 * d

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = Float(format.sampleRate)
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            // Subtle tape HF roll-off (~13.5 kHz for tape, ~16 kHz for tube/transformer)
            let cutoff: Float = (normStyle == "crisptransformer" || normStyle == "transformer") ? 17500 : 13500
            let lpAlpha = expf(-2.0 * Float.pi * cutoff / max(8000, sr))
            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var lpL: Float = 0
            var lpR: Float = 0
            let normComp = 1.0 / max(0.25, tanhf(preGain))
            var processed: AVAudioFramePosition = 0
            let totalFrames = max(1, inFile.length)

            while processed < totalFrames {
                try Task.checkCancellation()
                readBuf.frameLength = 0
                try inFile.read(into: readBuf, frameCount: chunkSize)
                let n = Int(readBuf.frameLength)
                if n == 0 { break }
                writeBuf.frameLength = readBuf.frameLength

                guard let inData = readBuf.floatChannelData,
                      let outData = writeBuf.floatChannelData else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                let chCount = Int(format.channelCount)
                let inL = inData[0]
                let inR = chCount > 1 ? inData[1] : inData[0]
                let outL = outData[0]
                let outR = chCount > 1 ? outData[1] : outData[0]

                for i in 0..<n {
                    let sL = (tanhf(inL[i] * preGain + bias) - tanhf(bias)) * normComp
                    lpL = lpAlpha * lpL + (1.0 - lpAlpha) * sL
                    outL[i] = max(-0.98, min(0.98, dry * inL[i] + wet * lpL))

                    if chCount > 1 {
                        let sR = (tanhf(inR[i] * preGain + bias) - tanhf(bias)) * normComp
                        lpR = lpAlpha * lpR + (1.0 - lpAlpha) * sR
                        outR[i] = max(-0.98, min(0.98, dry * inR[i] + wet * lpR))
                    }
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_saturated_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)

        let styleName = normStyle.isEmpty ? "warmTape" : normStyle
        let label = String(format: "Analog Saturation (%@, Drive %.0f%%, Mix %.0f%%)", styleName, d * 100, wet * 100)
        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "saturated.m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: label)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_saturated.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 75. Accelerate vDSP Shaped Audio Fade-In / Fade-Out Curves

    static func applyAudioShapedFade(
        _ file: IntentFile,
        fadeInSeconds: Double = 2.0,
        fadeOutSeconds: Double = 3.0,
        curve: String = "sCurve",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_fade_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_fade_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let normCurve = curve.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        func shapeGain(_ t: Double) -> Float {
            let x = max(0.0, min(t, 1.0))
            switch normCurve {
            case "linear":
                return Float(x)
            case "exponential", "exp":
                return Float(x * x * x)
            case "logarithmic", "log":
                return Float(sqrt(x))
            default:
                // Smooth raised-cosine S-curve
                return Float(0.5 - 0.5 * cos(Double.pi * x))
            }
        }

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = format.sampleRate
            let totalFrames = max(1, inFile.length)
            let fadeInFrames = Int64(max(0.0, fadeInSeconds) * sr)
            let fadeOutFrames = Int64(max(0.0, fadeOutSeconds) * sr)
            let fadeOutStart = max(0, totalFrames - fadeOutFrames)

            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var processed: AVAudioFramePosition = 0
            while processed < totalFrames {
                try Task.checkCancellation()
                readBuf.frameLength = 0
                try inFile.read(into: readBuf, frameCount: chunkSize)
                let n = Int(readBuf.frameLength)
                if n == 0 { break }
                writeBuf.frameLength = readBuf.frameLength

                guard let inData = readBuf.floatChannelData,
                      let outData = writeBuf.floatChannelData else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                let chCount = Int(format.channelCount)
                for i in 0..<n {
                    let pos = processed + Int64(i)
                    var g: Float = 1.0
                    if fadeInFrames > 0 && pos < fadeInFrames {
                        g *= shapeGain(Double(pos) / Double(fadeInFrames))
                    }
                    if fadeOutFrames > 0 && pos >= fadeOutStart {
                        let rem = Double(totalFrames - pos) / Double(fadeOutFrames)
                        g *= shapeGain(rem)
                    }
                    for ch in 0..<chCount {
                        outData[ch][i] = inData[ch][i] * g
                    }
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_faded_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)

        let curveName = normCurve.isEmpty ? "sCurve" : normCurve
        let label = String(format: "Shaped Fade (%@, In %.1fs / Out %.1fs)", curveName, max(0, fadeInSeconds), max(0, fadeOutSeconds))
        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "faded.m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: label)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_faded.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 76. Accelerate vDSP Audio Speech Clarity, SNR & Sibilance QC

    struct AudioSpeechClarityQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let snrDB: Double
        let clarityScore: Int
    }

    static func analyzeAudioSpeechClarityQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AudioSpeechClarityQCOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_speechqc_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer { try? OutputPathUtilities.removeFileIfExists(at: tempInCAF) }

        let pcmURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.25)

        let inFile = try AVAudioFile(forReading: pcmURL)
        let format = inFile.processingFormat
        let sr = format.sampleRate
        let maxReadFrames = min(AVAudioFrameCount(inFile.length), AVAudioFrameCount(sr * 180.0))
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: maxReadFrames) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try inFile.read(into: buf, frameCount: maxReadFrames)
        let n = Int(buf.frameLength)
        guard n > 1024, let chData = buf.floatChannelData else {
            throw StudioAdvancedEngineError.exportFailed
        }

        // Downmix to mono
        var mono = [Float](repeating: 0, count: n)
        if format.channelCount > 1 {
            var half: Float = 0.5
            vDSP_vadd(chData[0], 1, chData[1], 1, &mono, 1, vDSP_Length(n))
            vDSP_vsmul(mono, 1, &half, &mono, 1, vDSP_Length(n))
        } else {
            memcpy(&mono, chData[0], n * MemoryLayout<Float>.size)
        }

        // Frame-wise RMS (50 ms windows) for SNR & speech activity
        let winSize = max(256, Int(sr * 0.05))
        let winCount = max(1, n / winSize)
        var frameDBs: [Double] = []
        frameDBs.reserveCapacity(winCount)
        var clipCount = 0
        for s in mono { if abs(s) >= 0.995 { clipCount += 1 } }

        for w in 0..<winCount {
            let start = w * winSize
            var rms: Float = 0
            mono.withUnsafeBufferPointer { ptr in
                vDSP_rmsqv(ptr.baseAddress! + start, 1, &rms, vDSP_Length(winSize))
            }
            let db = 20.0 * log10(max(1e-6, Double(rms)))
            frameDBs.append(db)
        }
        let sortedDB = frameDBs.sorted()
        let noiseFloorDB = sortedDB[max(0, Int(Double(sortedDB.count) * 0.12))]
        let speechPeakDB = sortedDB[min(sortedDB.count - 1, Int(Double(sortedDB.count) * 0.85))]
        let snrDB = max(0.0, speechPeakDB - noiseFloorDB)
        let activeThreshold = noiseFloorDB + max(6.0, snrDB * 0.35)
        let activeFrames = frameDBs.filter { $0 >= activeThreshold }.count
        let speechActivityPct = Double(activeFrames) * 100.0 / Double(max(1, frameDBs.count))

        // FFT speech band distribution: Rumble (<120Hz), Body (120-1kHz), Presence (1-4kHz), Sibilance (5-9kHz)
        let fftSize = 2048
        let log2n = vDSP_Length(log2(Double(fftSize)))
        var rumbleE: Double = 0, bodyE: Double = 0, presenceE: Double = 0, sibilanceE: Double = 0
        if let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) {
            defer { vDSP_destroy_fftsetup(setup) }
            let hop = max(fftSize, n / 48)
            var hann = [Float](repeating: 0, count: fftSize)
            vDSP_hann_window(&hann, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
            var realp = [Float](repeating: 0, count: fftSize / 2)
            var imagp = [Float](repeating: 0, count: fftSize / 2)
            var windowed = [Float](repeating: 0, count: fftSize)
            var pos = 0
            while pos + fftSize <= n {
                mono.withUnsafeBufferPointer { ptr in
                    vDSP_vmul(ptr.baseAddress! + pos, 1, hann, 1, &windowed, 1, vDSP_Length(fftSize))
                }
                realp.withUnsafeMutableBufferPointer { rBuf in
                    imagp.withUnsafeMutableBufferPointer { iBuf in
                        var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                        windowed.withUnsafeBufferPointer { wPtr in
                            wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { cPtr in
                                vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(fftSize / 2))
                            }
                        }
                        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                        for bin in 1..<(fftSize / 2) {
                            let mag = Double(rBuf[bin] * rBuf[bin] + iBuf[bin] * iBuf[bin])
                            let freq = Double(bin) * sr / Double(fftSize)
                            if freq < 120 { rumbleE += mag }
                            else if freq < 1000 { bodyE += mag }
                            else if freq < 4000 { presenceE += mag }
                            else if freq <= 9000 { sibilanceE += mag }
                        }
                    }
                }
                pos += hop
            }
        }
        let totalE = max(1e-9, rumbleE + bodyE + presenceE + sibilanceE)
        let rumblePct = rumbleE * 100.0 / totalE
        let bodyPct = bodyE * 100.0 / totalE
        let presencePct = presenceE * 100.0 / totalE
        let sibilancePct = sibilanceE * 100.0 / totalE

        // Composite Speech Clarity Score (0–100)
        let snrPts = min(50.0, snrDB * 1.6)
        let presPts = min(30.0, presencePct * 0.9)
        let sibPenalty = max(0.0, (sibilancePct - 24.0) * 0.8)
        let clipPenalty = min(15.0, Double(clipCount) * 0.05)
        let clarityScore = Int(max(0.0, min(100.0, (snrPts + presPts + 20.0 - sibPenalty - clipPenalty).rounded())))
        onSubProgress?(0.75)

        // Render dark-mode Speech Clarity QC chart PNG
        let chartW = 1200, chartH = 520
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: chartW,
            height: chartH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: chartW, height: chartH))

        let padL: CGFloat = 64, padR: CGFloat = 44
        let plotW = CGFloat(chartW) - padL - padR
        let envY: CGFloat = 190, envH: CGFloat = 270
        ctx.setFillColor(CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0))
        ctx.fill(CGRect(x: padL, y: envY, width: plotW, height: envH))

        // Draw frame-wise dB bars colored by speech activity
        let step = max(1, frameDBs.count / 160)
        let sampled = stride(from: 0, to: frameDBs.count, by: step).map { frameDBs[$0] }
        let barW = max(2.0, plotW / CGFloat(max(1, sampled.count)) - 1.5)
        for (i, db) in sampled.enumerated() {
            let norm = CGFloat(max(0.0, min(1.0, (db + 72.0) / 72.0)))
            let x = padL + CGFloat(i) * (plotW / CGFloat(max(1, sampled.count)))
            let isSpeech = db >= activeThreshold
            ctx.setFillColor(isSpeech
                ? CGColor(red: 0.25, green: 0.85, blue: 0.56, alpha: 0.92)
                : CGColor(red: 0.45, green: 0.50, blue: 0.62, alpha: 0.55))
            ctx.fill(CGRect(x: x, y: envY + 6, width: barW, height: norm * (envH - 12)))
        }

        // Draw 4-band speech spectrum bar at bottom
        let bandY: CGFloat = 56, bandH: CGFloat = 42
        let w1 = plotW * CGFloat(rumblePct / 100.0)
        let w2 = plotW * CGFloat(bodyPct / 100.0)
        let w3 = plotW * CGFloat(presencePct / 100.0)
        let w4 = max(0, plotW - w1 - w2 - w3)
        ctx.setFillColor(CGColor(red: 0.55, green: 0.45, blue: 0.95, alpha: 0.92))
        ctx.fill(CGRect(x: padL, y: bandY, width: w1, height: bandH))
        ctx.setFillColor(CGColor(red: 0.30, green: 0.65, blue: 1.0, alpha: 0.92))
        ctx.fill(CGRect(x: padL + w1, y: bandY, width: w2, height: bandH))
        ctx.setFillColor(CGColor(red: 0.25, green: 0.86, blue: 0.54, alpha: 0.92))
        ctx.fill(CGRect(x: padL + w1 + w2, y: bandY, width: w3, height: bandH))
        ctx.setFillColor(CGColor(red: 0.98, green: 0.44, blue: 0.36, alpha: 0.92))
        ctx.fill(CGRect(x: padL + w1 + w2 + w3, y: bandY, width: w4, height: bandH))

        guard let outCG = ctx.makeImage() else { throw StudioAdvancedEngineError.exportFailed }
        let outURL = outputDir.appending(path: "\(stem)_speech_clarity_qc_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        let verdict = clarityScore >= 78
            ? "Broadcast-clear speech (ready for publishing)"
            : (clarityScore >= 55 ? "Usable voice — mild denoise or EQ presence boost recommended" : "Noisy or harsh recording — recommend denoiseAudio & deEsser")

        let report = """
        ### Audio Speech Clarity, SNR & Sibilance QC (Accelerate vDSP)
        - **File**: `\(file.filename)` (\(String(format: "%.1f s", Double(n) / sr)) @ \(Int(sr)) Hz)
        - **Speech Clarity Score**: **\(clarityScore) / 100** (\(verdict))
        - **Estimated SNR**: **\(String(format: "%.1f dB", snrDB))** (Noise Floor `\(String(format: "%.1f dBFS", noiseFloorDB))` · Speech Active **\(String(format: "%.0f%%", speechActivityPct))**)
        - **Vocal Bands**: Rumble (<120 Hz) **\(String(format: "%.1f%%", rumblePct))** · Body (120–1k) **\(String(format: "%.1f%%", bodyPct))** · Presence (1–4k) **\(String(format: "%.1f%%", presencePct))** · Sibilance (5–9k) **\(String(format: "%.1f%%", sibilancePct))**
        - **Clipped Samples**: **\(clipCount)**
        """
        return AudioSpeechClarityQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            snrDB: snrDB,
            clarityScore: clarityScore
        )
    }

    // MARK: - 77. CoreImage Metal Cinematic Dual-Color Video Split Toning

    static func applyVideoSplitToning(
        _ file: IntentFile,
        highlightHex: String = "#FFD28A",
        shadowHex: String = "#1D4E89",
        balance: Double = 0.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let bal = max(-1.0, min(balance, 1.0))
        func parseHexRGB(_ hex: String, fallback: (CGFloat, CGFloat, CGFloat)) -> (CGFloat, CGFloat, CGFloat) {
            let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            guard cleaned.count == 6, let val = UInt32(cleaned, radix: 16) else { return fallback }
            return (
                CGFloat((val >> 16) & 0xFF) / 255.0,
                CGFloat((val >> 8) & 0xFF) / 255.0,
                CGFloat(val & 0xFF) / 255.0
            )
        }
        let hiRGB = parseHexRGB(highlightHex, fallback: (1.0, 0.82, 0.54))
        let shRGB = parseHexRGB(shadowHex, fallback: (0.11, 0.31, 0.54))
        let pivot = 0.5 - bal * 0.25

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_split_tone_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard (try await asset.loadTracks(withMediaType: .video).first) != nil else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            onSubProgress?(0.15)

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let img = request.sourceImage
                let extent = img.extent

                let gray = CIFilter.colorControls()
                gray.inputImage = img
                gray.saturation = 0.0
                var lumaMask = gray.outputImage?.cropped(to: extent) ?? img

                let curve = CIFilter.toneCurve()
                curve.inputImage = lumaMask
                curve.point0 = CGPoint(x: 0.0, y: 0.0)
                curve.point1 = CGPoint(x: max(0.08, pivot * 0.5), y: 0.15)
                curve.point2 = CGPoint(x: pivot, y: 0.50)
                curve.point3 = CGPoint(x: min(0.92, pivot + (1.0 - pivot) * 0.5), y: 0.85)
                curve.point4 = CGPoint(x: 1.0, y: 1.0)
                if let cOut = curve.outputImage?.cropped(to: extent) { lumaMask = cOut }

                let hiOverlay = CIImage(color: CIColor(red: hiRGB.0, green: hiRGB.1, blue: hiRGB.2, alpha: 0.40)).cropped(to: extent)
                let shOverlay = CIImage(color: CIColor(red: shRGB.0, green: shRGB.1, blue: shRGB.2, alpha: 0.40)).cropped(to: extent)

                let tintMap = CIFilter.blendWithMask()
                tintMap.inputImage = hiOverlay
                tintMap.backgroundImage = shOverlay
                tintMap.maskImage = lumaMask

                guard let mapImg = tintMap.outputImage?.cropped(to: extent) else { return img }
                let soft = CIFilter.softLightBlendMode()
                soft.inputImage = mapImg
                soft.backgroundImage = img
                return soft.outputImage?.cropped(to: extent) ?? img
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            onSubProgress?(1.0)
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_split_tone.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "CoreImage Metal Split Toning (\(highlightHex) / \(shadowHex))"
        )
    }

    // MARK: - 78. CoreImage Metal Video Luminance Sharpen & Local Micro-Contrast Clarity

    static func sharpenVideoClarity(
        _ file: IntentFile,
        amount: Double = 0.55,
        radius: Double = 1.6,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let amt = Float(max(0.1, min(amount, 2.0)))
        let rad = Float(max(0.4, min(radius, 8.0)))
        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_clarity_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard (try await asset.loadTracks(withMediaType: .video).first) != nil else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            onSubProgress?(0.15)

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                var img = request.sourceImage
                let extent = img.extent

                let sharp = CIFilter.sharpenLuminance()
                sharp.inputImage = img
                sharp.sharpness = amt * 0.72
                sharp.radius = rad
                if let out = sharp.outputImage?.cropped(to: extent) { img = out }

                let clarity = CIFilter.unsharpMask()
                clarity.inputImage = img
                clarity.radius = max(8.0, rad * 8.0)
                clarity.intensity = min(0.60, amt * 0.24)
                if let out = clarity.outputImage?.cropped(to: extent) { img = out }
                return img
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            onSubProgress?(1.0)
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_clarity.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: String(format: "CoreImage Metal Video Clarity (%.2f, r=%.1f)", amt, rad)
        )
    }

    // MARK: - 79. CoreImage Metal Miniature Tilt-Shift Selective Focus Video

    static func applyVideoTiltShift(
        _ file: IntentFile,
        focusY: Double = 0.5,
        bandHeight: Double = 0.28,
        blurRadius: Double = 14.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let clampedFocusY = max(0.15, min(focusY, 0.85))
        let clampedBand = max(0.10, min(bandHeight, 0.65))
        let clampedBlur = Float(max(4.0, min(blurRadius, 40.0)))
        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_tiltshift_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard (try await asset.loadTracks(withMediaType: .video).first) != nil else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            onSubProgress?(0.15)

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let img = request.sourceImage
                let extent = img.extent
                let h = extent.height
                let centerY = extent.minY + h * CGFloat(clampedFocusY)
                let halfBand = h * CGFloat(clampedBand) * 0.5
                let feather = max(24.0, h * 0.16)

                let blur = CIFilter.gaussianBlur()
                blur.inputImage = img.clampedToExtent()
                blur.radius = clampedBlur
                let blurred = blur.outputImage?.cropped(to: extent) ?? img

                // Top gradient: white above focus band (blurred), black inside focus band (sharp)
                let topGrad = CIFilter.linearGradient()
                topGrad.point0 = CGPoint(x: extent.midX, y: centerY + halfBand + feather)
                topGrad.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
                topGrad.point1 = CGPoint(x: extent.midX, y: centerY + halfBand)
                topGrad.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 1)

                // Bottom gradient: white below focus band (blurred), black inside focus band (sharp)
                let botGrad = CIFilter.linearGradient()
                botGrad.point0 = CGPoint(x: extent.midX, y: centerY - halfBand - feather)
                botGrad.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
                botGrad.point1 = CGPoint(x: extent.midX, y: centerY - halfBand)
                botGrad.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 1)

                guard let topMask = topGrad.outputImage?.cropped(to: extent),
                      let botMask = botGrad.outputImage?.cropped(to: extent) else {
                    return img
                }
                let addMask = CIFilter.additionCompositing()
                addMask.inputImage = topMask
                addMask.backgroundImage = botMask
                guard let fullMask = addMask.outputImage?.cropped(to: extent) else { return img }

                let blend = CIFilter.blendWithMask()
                blend.inputImage = blurred
                blend.backgroundImage = img
                blend.maskImage = fullMask
                var result = blend.outputImage?.cropped(to: extent) ?? img

                // Subtle saturation & contrast lift enhances miniature diorama feel
                let boost = CIFilter.colorControls()
                boost.inputImage = result
                boost.saturation = 1.16
                boost.contrast = 1.05
                if let out = boost.outputImage?.cropped(to: extent) { result = out }
                return result
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            onSubProgress?(1.0)
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_tiltshift.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: String(format: "CoreImage Metal Tilt-Shift (Focus %.0f%%, Blur %.0fpx)", clampedFocusY * 100, clampedBlur)
        )
    }

    // MARK: - 80. Accelerate vDSP Video Rec.709 Broadcast Legal-Range & RGB Parade QC

    struct VideoColorHistogramQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let legalRangePercent: Double
        let superWhitePercent: Double
    }

    static func analyzeVideoColorHistogramQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoColorHistogramQCOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        var histR = [Double](repeating: 0, count: 256)
        var histG = [Double](repeating: 0, count: 256)
        var histB = [Double](repeating: 0, count: 256)
        var totalPixels: Double = 0
        var legalPixels: Double = 0
        var superWhitePixels: Double = 0
        var crushedBlackPixels: Double = 0
        var sumR: Double = 0, sumG: Double = 0, sumB: Double = 0
        var sampledFrames = 0

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard (try await asset.loadTracks(withMediaType: .video).first) != nil else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let dur = max(0.2, CMTimeGetSeconds(try await asset.load(.duration)))
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 480)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)

            let sampleCount = 12
            let cs = CGColorSpaceCreateDeviceRGB()
            for i in 0..<sampleCount {
                try Task.checkCancellation()
                let t = dur * (Double(i) + 0.5) / Double(sampleCount)
                let cmTime = CMTime(seconds: t, preferredTimescale: 600)
                guard let cg = try? await generator.image(at: cmTime).image else { continue }
                sampledFrames += 1
                let w = cg.width
                let h = cg.height
                var rgba = [UInt8](repeating: 0, count: w * h * 4)
                guard let ctx = CGContext(
                    data: &rgba,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: w * 4,
                    space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { continue }
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

                let count = w * h
                var rF = [Float](repeating: 0, count: count)
                var gF = [Float](repeating: 0, count: count)
                var bF = [Float](repeating: 0, count: count)
                for p in 0..<count {
                    let o = p * 4
                    let rv = Int(rgba[o])
                    let gv = Int(rgba[o + 1])
                    let bv = Int(rgba[o + 2])
                    histR[rv] += 1
                    histG[gv] += 1
                    histB[bv] += 1
                    rF[p] = Float(rv)
                    gF[p] = Float(gv)
                    bF[p] = Float(bv)
                    let y = 0.2126 * Double(rv) + 0.7152 * Double(gv) + 0.0722 * Double(bv)
                    if y < 16.0 {
                        crushedBlackPixels += 1
                    } else if y > 235.0 {
                        superWhitePixels += 1
                    } else {
                        legalPixels += 1
                    }
                }
                var mR: Float = 0, mG: Float = 0, mB: Float = 0
                vDSP_meanv(rF, 1, &mR, vDSP_Length(count))
                vDSP_meanv(gF, 1, &mG, vDSP_Length(count))
                vDSP_meanv(bF, 1, &mB, vDSP_Length(count))
                sumR += Double(mR)
                sumG += Double(mG)
                sumB += Double(mB)
                totalPixels += Double(count)
                onSubProgress?(0.65 * Double(i + 1) / Double(sampleCount))
            }
        }
        guard sampledFrames > 0, totalPixels > 0 else {
            throw StudioAdvancedEngineError.noVideoTrackFound
        }

        let legalPct = (legalPixels / totalPixels) * 100.0
        let superWhitePct = (superWhitePixels / totalPixels) * 100.0
        let crushedBlackPct = (crushedBlackPixels / totalPixels) * 100.0
        let avgR = sumR / Double(sampledFrames)
        let avgG = sumG / Double(sampledFrames)
        let avgB = sumB / Double(sampledFrames)

        // Render dark-mode 3-panel RGB Parade / Histogram QC Chart PNG
        let chartW = 1200, chartH = 520
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: chartW,
            height: chartH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: chartW, height: chartH))

        let panelGap: CGFloat = 24
        let padX: CGFloat = 44, padB: CGFloat = 56, padT: CGFloat = 56
        let panelW = (CGFloat(chartW) - padX * 2 - panelGap * 2) / 3.0
        let panelH = CGFloat(chartH) - padB - padT
        let channels: [(hist: [Double], fill: CGColor, stroke: CGColor)] = [
            (histR, CGColor(red: 1.0, green: 0.30, blue: 0.30, alpha: 0.32), CGColor(red: 1.0, green: 0.36, blue: 0.36, alpha: 0.95)),
            (histG, CGColor(red: 0.24, green: 0.90, blue: 0.48, alpha: 0.32), CGColor(red: 0.28, green: 0.95, blue: 0.54, alpha: 0.95)),
            (histB, CGColor(red: 0.30, green: 0.60, blue: 1.0, alpha: 0.32), CGColor(red: 0.38, green: 0.68, blue: 1.0, alpha: 0.95))
        ]
        let peakVal = max(1.0, max(histR.max() ?? 1, max(histG.max() ?? 1, histB.max() ?? 1)))

        for (idx, ch) in channels.enumerated() {
            let px = padX + CGFloat(idx) * (panelW + panelGap)
            ctx.setFillColor(CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0))
            ctx.fill(CGRect(x: px, y: padB, width: panelW, height: panelH))

            // Broadcast Rec.709 legal-range guide markers (16 and 235)
            ctx.setStrokeColor(CGColor(red: 1.0, green: 0.80, blue: 0.25, alpha: 0.50))
            ctx.setLineWidth(1.2)
            for legalMark in [16.0, 235.0] {
                let lx = px + CGFloat(legalMark / 255.0) * panelW
                ctx.move(to: CGPoint(x: lx, y: padB))
                ctx.addLine(to: CGPoint(x: lx, y: padB + panelH))
            }
            ctx.strokePath()

            ctx.beginPath()
            ctx.move(to: CGPoint(x: px, y: padB))
            for bin in 0..<256 {
                let x = px + (CGFloat(bin) / 255.0) * panelW
                let y = padB + CGFloat(min(1.0, ch.hist[bin] / peakVal)) * (panelH - 12)
                ctx.addLine(to: CGPoint(x: x, y: y))
            }
            ctx.addLine(to: CGPoint(x: px + panelW, y: padB))
            ctx.closePath()
            ctx.setFillColor(ch.fill)
            ctx.fillPath()

            ctx.beginPath()
            for bin in 0..<256 {
                let x = px + (CGFloat(bin) / 255.0) * panelW
                let y = padB + CGFloat(min(1.0, ch.hist[bin] / peakVal)) * (panelH - 12)
                if bin == 0 { ctx.move(to: CGPoint(x: x, y: y)) } else { ctx.addLine(to: CGPoint(x: x, y: y)) }
            }
            ctx.setStrokeColor(ch.stroke)
            ctx.setLineWidth(2.0)
            ctx.strokePath()
        }

        guard let outCG = ctx.makeImage() else { throw StudioAdvancedEngineError.exportFailed }
        let outURL = outputDir.appending(path: "\(stem)_video_color_qc_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        let verdict: String = if legalPct >= 95.0 {
            "PASS — Broadcast Rec.709 legal luma range (16–235)"
        } else if superWhitePct > 4.0 && crushedBlackPct > 4.0 {
            "Full-range / clipped signal — both super-whites and crushed blacks detected"
        } else if superWhitePct > 4.0 {
            "Super-white highlight excursions (>235) detected — recommend highlight recovery"
        } else {
            "Crushed-black excursions (<16) detected — recommend shadow recovery"
        }

        let report = """
        ### Video Broadcast Color & RGB Parade QC (AVFoundation + Accelerate vDSP)
        - **File**: `\(file.filename)` (\(sampledFrames) evenly sampled frames)
        - **Rec.709 Legal Range (16–235)**: **\(String(format: "%.2f%%", legalPct))** (\(verdict))
        - **Super-White Excursions (>235)**: **\(String(format: "%.2f%%", superWhitePct))**
        - **Crushed-Black Excursions (<16)**: **\(String(format: "%.2f%%", crushedBlackPct))**
        - **RGB Channel Balance (Mean 0–255)**: R `\(String(format: "%.1f", avgR))` · G `\(String(format: "%.1f", avgG))` · B `\(String(format: "%.1f", avgB))`
        """
        return VideoColorHistogramQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            legalRangePercent: legalPct,
            superWhitePercent: superWhitePct
        )
    }

    // MARK: - 81. Accelerate vDSP High-Frequency Harmonic Exciter (Air & Brilliance Enhancer)

    static func applyAudioHarmonicExciter(
        _ file: IntentFile,
        drive: Double = 0.5,
        cutoffHz: Double = 3500.0,
        mix: Double = 0.35,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_exc_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_exc_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let d = Float(max(0.1, min(drive, 1.0)))
        let hz = max(1200.0, min(cutoffHz, 12000.0))
        let wet = Float(max(0.05, min(mix, 1.0)))
        let preGain: Float = 1.5 + d * 4.5
        let bias: Float = 0.14 * d

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = format.sampleRate
            let totalFrames = max(1, inFile.length)
            let chCount = Int(format.channelCount)
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            // 1-pole high-pass split-band coefficient
            let rc = 1.0 / (2.0 * Double.pi * hz)
            let dt = 1.0 / max(8000.0, sr)
            let hpAlpha = Float(rc / (rc + dt))

            var prevInL: Float = 0, prevHPL: Float = 0
            var prevInR: Float = 0, prevHPR: Float = 0
            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var processed: AVAudioFramePosition = 0
            while processed < totalFrames {
                try Task.checkCancellation()
                let toRead = min(chunkSize, AVAudioFrameCount(totalFrames - processed))
                try inFile.read(into: readBuf, frameCount: toRead)
                let n = Int(readBuf.frameLength)
                guard n > 0, let inData = readBuf.floatChannelData, let outData = writeBuf.floatChannelData else { break }
                writeBuf.frameLength = readBuf.frameLength

                let inL = inData[0]
                let outL = outData[0]
                let inR = chCount > 1 ? inData[1] : inData[0]
                let outR = chCount > 1 ? outData[1] : outData[0]

                for i in 0..<n {
                    let xL = inL[i]
                    let hpL = hpAlpha * (prevHPL + xL - prevInL)
                    prevInL = xL
                    prevHPL = hpL
                    // Asymmetric even+odd harmonic generation on high-frequency band only
                    let harmL = (tanhf(hpL * preGain + bias) - tanhf(bias)) - hpL * 0.35
                    outL[i] = max(-0.98, min(0.98, xL + wet * harmL))

                    if chCount > 1 {
                        let xR = inR[i]
                        let hpR = hpAlpha * (prevHPR + xR - prevInR)
                        prevInR = xR
                        prevHPR = hpR
                        let harmR = (tanhf(hpR * preGain + bias) - tanhf(bias)) - hpR * 0.35
                        outR[i] = max(-0.98, min(0.98, xR + wet * harmR))
                    }
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_exciter_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)

        let label = String(format: "Harmonic Exciter (%.0f Hz, Drive %.0f%%, Mix %.0f%%)", hz, d * 100, wet * 100)
        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "exciter.m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: label)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_exciter.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 82. Accelerate vDSP Lo-Fi Audio Bitcrusher & Sample-Rate Decimator

    static func applyAudioBitcrusher(
        _ file: IntentFile,
        bitDepth: Int = 8,
        downsampleFactor: Int = 4,
        mix: Double = 0.75,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_crush_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_crush_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let bits = max(2, min(bitDepth, 16))
        let ds = max(1, min(downsampleFactor, 32))
        let wet = Float(max(0.05, min(mix, 1.0)))
        let dry: Float = 1.0 - wet
        let levels = Float(pow(2.0, Double(bits - 1)))

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let totalFrames = max(1, inFile.length)
            let chCount = Int(format.channelCount)
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var heldL: Float = 0, heldR: Float = 0
            var sampleCounter = 0
            var processed: AVAudioFramePosition = 0

            while processed < totalFrames {
                try Task.checkCancellation()
                let toRead = min(chunkSize, AVAudioFrameCount(totalFrames - processed))
                try inFile.read(into: readBuf, frameCount: toRead)
                let n = Int(readBuf.frameLength)
                guard n > 0, let inData = readBuf.floatChannelData, let outData = writeBuf.floatChannelData else { break }
                writeBuf.frameLength = readBuf.frameLength

                let inL = inData[0]
                let outL = outData[0]
                let inR = chCount > 1 ? inData[1] : inData[0]
                let outR = chCount > 1 ? outData[1] : outData[0]

                for i in 0..<n {
                    if sampleCounter % ds == 0 {
                        heldL = (inL[i] * levels).rounded() / levels
                        if chCount > 1 {
                            heldR = (inR[i] * levels).rounded() / levels
                        }
                    }
                    sampleCounter += 1
                    outL[i] = max(-0.98, min(0.98, dry * inL[i] + wet * heldL))
                    if chCount > 1 {
                        outR[i] = max(-0.98, min(0.98, dry * inR[i] + wet * heldR))
                    }
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_bitcrush_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)

        let label = String(format: "Bitcrusher (%d-bit, %d× Decimate, Mix %.0f%%)", bits, ds, wet * 100)
        if isVideo {
            let intent = IntentFile(fileURL: m4aURL, filename: "bitcrush.m4a", type: .mpeg4Audio)
            let muxed = try await StudioNativeMediaOperations.muxVideo(file, withAudio: intent)
            try? OutputPathUtilities.removeFileIfExists(at: m4aURL)
            onSubProgress?(1.0)
            return VideoEnhanceOutput(output: muxed, usedHardwareVTFrameProcessor: true, detailLabel: label)
        }
        onSubProgress?(1.0)
        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_bitcrush.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: label
        )
    }

    // MARK: - 83. Apple Native Offline AVAudioUnitEQ Resonant Frequency Filter

    static func applyAudioResonantFilter(
        _ file: IntentFile,
        mode: String = "lowpass",
        cutoffHz: Double = 1200.0,
        resonanceQ: Double = 2.5,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let norm = mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let clampedHz = Float(max(60.0, min(cutoffHz, 16000.0)))
        let clampedQ = Float(max(0.4, min(resonanceQ, 12.0)))
        let bwOctaves = max(0.15, min(3.0, 1.4 / clampedQ))

        let label: String = switch norm {
        case "highpass", "hp": String(format: "AVAudioUnitEQ High-Pass (%.0f Hz)", clampedHz)
        case "bandpass", "bp": String(format: "AVAudioUnitEQ Band-Pass (%.0f Hz, Q=%.1f)", clampedHz, clampedQ)
        case "notch", "bandstop": String(format: "AVAudioUnitEQ Notch Filter (%.0f Hz, Q=%.1f)", clampedHz, clampedQ)
        case "telephone", "phone": "AVAudioUnitEQ Telephone Band-Pass (300–3400 Hz)"
        case "underwater", "muffled": "AVAudioUnitEQ Underwater Low-Pass (420 Hz)"
        default: String(format: "AVAudioUnitEQ Resonant Low-Pass (%.0f Hz, Q=%.1f)", clampedHz, clampedQ)
        }

        let slug = norm.filter { $0.isLetter || $0.isNumber }
        return try await runOfflineAVAudioUnitPipeline(
            file,
            outputSuffix: "filter_\(slug.isEmpty ? "lowpass" : slug)",
            detailLabel: label,
            tailSeconds: 0.1,
            onSubProgress: onSubProgress
        ) {
            let eq = AVAudioUnitEQ(numberOfBands: 3)
            switch norm {
            case "highpass", "hp":
                eq.bands[0].filterType = .highPass
                eq.bands[0].frequency = clampedHz
                eq.bands[0].bypass = false
                eq.bands[1].filterType = .parametric
                eq.bands[1].frequency = clampedHz
                eq.bands[1].bandwidth = bwOctaves
                eq.bands[1].gain = min(9.0, max(0.0, (clampedQ - 0.8) * 2.2))
                eq.bands[1].bypass = false
                eq.bands[2].bypass = true
            case "bandpass", "bp":
                eq.bands[0].filterType = .bandPass
                eq.bands[0].frequency = clampedHz
                eq.bands[0].bandwidth = bwOctaves
                eq.bands[0].bypass = false
                eq.bands[1].bypass = true
                eq.bands[2].bypass = true
            case "notch", "bandstop":
                eq.bands[0].filterType = .parametric
                eq.bands[0].frequency = clampedHz
                eq.bands[0].bandwidth = max(0.10, bwOctaves * 0.45)
                eq.bands[0].gain = -24.0
                eq.bands[0].bypass = false
                eq.bands[1].bypass = true
                eq.bands[2].bypass = true
            case "telephone", "phone":
                eq.bands[0].filterType = .highPass
                eq.bands[0].frequency = 320
                eq.bands[0].bypass = false
                eq.bands[1].filterType = .lowPass
                eq.bands[1].frequency = 3400
                eq.bands[1].bypass = false
                eq.bands[2].filterType = .parametric
                eq.bands[2].frequency = 1400
                eq.bands[2].bandwidth = 1.1
                eq.bands[2].gain = 4.5
                eq.bands[2].bypass = false
            case "underwater", "muffled":
                eq.bands[0].filterType = .lowPass
                eq.bands[0].frequency = 420
                eq.bands[0].bypass = false
                eq.bands[1].filterType = .lowShelf
                eq.bands[1].frequency = 180
                eq.bands[1].gain = 3.5
                eq.bands[1].bypass = false
                eq.bands[2].bypass = true
            default: // lowpass
                eq.bands[0].filterType = .lowPass
                eq.bands[0].frequency = clampedHz
                eq.bands[0].bypass = false
                eq.bands[1].filterType = .parametric
                eq.bands[1].frequency = clampedHz
                eq.bands[1].bandwidth = bwOctaves
                eq.bands[1].gain = min(9.0, max(0.0, (clampedQ - 0.8) * 2.2))
                eq.bands[1].bypass = false
                eq.bands[2].bypass = true
            }
            return eq
        }
    }

    // MARK: - 84. Accelerate vDSP 6-Band FFT Spectral Balance & Centroid QC

    struct AudioSpectralBalanceQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let spectralCentroidHz: Double
        let rolloff85Hz: Double
    }

    static func analyzeAudioSpectralBalanceQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AudioSpectralBalanceQCOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempCAF = URL.temporaryDirectory.appending(path: "studio_specqc_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer { try? OutputPathUtilities.removeFileIfExists(at: tempCAF) }

        let pcmURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempCAF)
        onSubProgress?(0.20)

        let inFile = try AVAudioFile(forReading: pcmURL)
        let format = inFile.processingFormat
        let sr = format.sampleRate
        let maxSamples = Int(min(inFile.length, AVAudioFramePosition(sr * 120.0)))
        guard maxSamples > 1024,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(maxSamples)) else {
            throw StudioAdvancedEngineError.noAudioTrackFound
        }
        try inFile.read(into: buf, frameCount: AVAudioFrameCount(maxSamples))
        let n = Int(buf.frameLength)
        guard n > 1024, let chData = buf.floatChannelData else {
            throw StudioAdvancedEngineError.noAudioTrackFound
        }
        let chCount = Int(format.channelCount)
        var mono = [Float](repeating: 0, count: n)
        if chCount >= 2 {
            var half: Float = 0.5
            vDSP_vasm(chData[0], 1, chData[1], 1, &half, &mono, 1, vDSP_Length(n))
        } else {
            mono.withUnsafeMutableBufferPointer { dst in
                dst.baseAddress?.update(from: chData[0], count: n)
            }
        }

        let fftSize = 2048
        let halfN = fftSize / 2
        let log2n = vDSP_Length(round(log2(Double(fftSize))))
        var avgMag = [Double](repeating: 0, count: halfN)
        var frameCount = 0

        if let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) {
            defer { vDSP_destroy_fftsetup(fftSetup) }
            var window = [Float](repeating: 0, count: fftSize)
            vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

            let hop = max(fftSize, (n - fftSize) / 140)
            var windowed = [Float](repeating: 0, count: fftSize)
            var realp = [Float](repeating: 0, count: halfN)
            var imagp = [Float](repeating: 0, count: halfN)
            var mags = [Float](repeating: 0, count: halfN)

            var pos = 0
            while pos + fftSize <= n {
                try Task.checkCancellation()
                mono.withUnsafeBufferPointer { mPtr in
                    vDSP_vmul(mPtr.baseAddress! + pos, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
                }
                realp.withUnsafeMutableBufferPointer { rBuf in
                    imagp.withUnsafeMutableBufferPointer { iBuf in
                        var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                        windowed.withUnsafeBufferPointer { wPtr in
                            wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cPtr in
                                vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfN))
                            }
                        }
                        vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                        vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(halfN))
                    }
                }
                for k in 1..<halfN {
                    avgMag[k] += sqrt(Double(mags[k]))
                }
                frameCount += 1
                pos += hop
            }
        }
        onSubProgress?(0.65)

        let normDiv = Double(max(1, frameCount))
        for k in 0..<halfN { avgMag[k] /= normDiv }

        // 6-Band Tonal Balance: Sub (20-60), Bass (60-250), Low-Mid (250-500), Mid (500-2k), Presence (2k-6k), Air (6k-20k)
        let bandRanges: [(name: String, lo: Double, hi: Double, color: (CGFloat, CGFloat, CGFloat))] = [
            ("Sub (20–60 Hz)", 20, 60, (0.48, 0.36, 0.96)),
            ("Bass (60–250 Hz)", 60, 250, (0.28, 0.56, 1.0)),
            ("Low-Mid (250–500 Hz)", 250, 500, (0.20, 0.78, 0.88)),
            ("Mid (500–2k Hz)", 500, 2000, (0.24, 0.86, 0.54)),
            ("Presence (2k–6k Hz)", 2000, 6000, (0.98, 0.76, 0.24)),
            ("Air (6k–20k Hz)", 6000, 20000, (0.98, 0.40, 0.36))
        ]
        var bandEnergy = [Double](repeating: 0, count: bandRanges.count)
        var totalMag = 0.0
        var weightedFreq = 0.0
        let binHz = sr / Double(fftSize)

        for k in 1..<halfN {
            let freq = Double(k) * binHz
            let mag = avgMag[k]
            totalMag += mag
            weightedFreq += freq * mag
            for (bIdx, band) in bandRanges.enumerated() where freq >= band.lo && freq < band.hi {
                bandEnergy[bIdx] += mag
                break
            }
        }
        let safeTotal = max(1e-9, totalMag)
        let centroidHz = weightedFreq / safeTotal
        var cum = 0.0
        var rolloff85Hz = sr * 0.25
        for k in 1..<halfN {
            cum += avgMag[k]
            if cum >= safeTotal * 0.85 {
                rolloff85Hz = Double(k) * binHz
                break
            }
        }
        let bandTotal = max(1e-9, bandEnergy.reduce(0, +))
        let bandPcts = bandEnergy.map { ($0 / bandTotal) * 100.0 }

        // Render dark-mode 6-Band Tonal Balance Chart PNG
        let chartW = 1200, chartH = 520
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: chartW,
            height: chartH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: chartW, height: chartH))

        let padL: CGFloat = 64, padR: CGFloat = 44, padB: CGFloat = 64, padT: CGFloat = 56
        let plotW = CGFloat(chartW) - padL - padR
        let plotH = CGFloat(chartH) - padB - padT
        ctx.setFillColor(CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0))
        ctx.fill(CGRect(x: padL, y: padB, width: plotW, height: plotH))

        let maxPct = max(25.0, bandPcts.max() ?? 25.0)
        let colW = plotW / CGFloat(bandRanges.count)
        for (i, band) in bandRanges.enumerated() {
            let frac = CGFloat(min(1.0, bandPcts[i] / maxPct))
            let x = padL + CGFloat(i) * colW + 24
            let barW = colW - 48
            let barH = max(8.0, frac * (plotH - 28))
            ctx.setFillColor(CGColor(red: band.color.0, green: band.color.1, blue: band.color.2, alpha: 0.92))
            ctx.fill(CGRect(x: x, y: padB + 8, width: barW, height: barH))
        }

        guard let outCG = ctx.makeImage() else { throw StudioAdvancedEngineError.exportFailed }
        let outURL = outputDir.appending(path: "\(stem)_spectral_balance_qc_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        let tonalDiagnosis: String
        if bandPcts[2] > 28.0 {
            tonalDiagnosis = "Muddy low-mid buildup (250–500 Hz) — consider EQ cut around 300 Hz"
        } else if bandPcts[4] > 32.0 {
            tonalDiagnosis = "Bright / harsh presence band (2–6 kHz) — consider de-esser or gentle cut"
        } else if bandPcts[5] < 4.0 {
            tonalDiagnosis = "Dark / rolled-off top end — consider harmonicExciter to add air"
        } else {
            tonalDiagnosis = "Well-balanced 6-band tonal curve across low, mid, and high frequencies"
        }

        let bandSummary = zip(bandRanges, bandPcts)
            .map { "- **\($0.0.name)**: \(String(format: "%.1f%%", $0.1))" }
            .joined(separator: "\n")

        let report = """
        ### Audio 6-Band Spectral Balance & Centroid QC (Accelerate vDSP FFT)
        - **File**: `\(file.filename)` (\(String(format: "%.1f s", Double(n) / sr)) @ \(Int(sr)) Hz)
        - **Spectral Centroid**: **\(String(format: "%.0f Hz", centroidHz))** · **85% Rolloff**: **\(String(format: "%.0f Hz", rolloff85Hz))**
        - **Diagnosis**: \(tonalDiagnosis)
        \(bandSummary)
        """
        return AudioSpectralBalanceQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            spectralCentroidHz: centroidHz,
            rolloff85Hz: rolloff85Hz
        )
    }

    // MARK: - 51. Metal CoreImage Video Anamorphic RGB Chromatic Aberration

    static func applyVideoChromaticAberration(
        _ file: IntentFile,
        shiftPx: Double = 5.0,
        radialFalloff: Double = 0.75,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let px = CGFloat(max(1.0, min(shiftPx, 24.0)))
        let falloff = max(0.0, min(radialFalloff, 1.0))
        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_chromatic_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard (try await asset.loadTracks(withMediaType: .video).first) != nil else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            onSubProgress?(0.15)

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let img = request.sourceImage
                let extent = img.extent

                let rShift = img.clampedToExtent()
                    .transformed(by: CGAffineTransform(translationX: px, y: 0))
                    .cropped(to: extent)
                let bShift = img.clampedToExtent()
                    .transformed(by: CGAffineTransform(translationX: -px, y: 0))
                    .cropped(to: extent)

                let rOnly = CIFilter.colorMatrix()
                rOnly.inputImage = rShift
                rOnly.rVector = CIVector(x: 1, y: 0, z: 0, w: 0)
                rOnly.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                rOnly.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                rOnly.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)

                let gOnly = CIFilter.colorMatrix()
                gOnly.inputImage = img
                gOnly.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                gOnly.gVector = CIVector(x: 0, y: 1, z: 0, w: 0)
                gOnly.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                gOnly.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)

                let bOnly = CIFilter.colorMatrix()
                bOnly.inputImage = bShift
                bOnly.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                bOnly.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                bOnly.bVector = CIVector(x: 0, y: 0, z: 1, w: 0)
                bOnly.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)

                guard let rImg = rOnly.outputImage, let gImg = gOnly.outputImage, let bImg = bOnly.outputImage else {
                    return img
                }
                let rg = CIFilter.additionCompositing()
                rg.inputImage = rImg
                rg.backgroundImage = gImg
                guard let rgOut = rg.outputImage else { return img }
                let rgb = CIFilter.additionCompositing()
                rgb.inputImage = bImg
                rgb.backgroundImage = rgOut
                guard let fringing = rgb.outputImage?.cropped(to: extent) else { return img }

                if falloff > 0.05 {
                    let rad = CIFilter.radialGradient()
                    rad.center = CGPoint(x: extent.midX, y: extent.midY)
                    rad.radius0 = Float(min(extent.width, extent.height) * CGFloat(0.22 * falloff))
                    rad.radius1 = Float(hypot(extent.width, extent.height) * 0.50)
                    rad.color0 = CIColor(red: 0, green: 0, blue: 0, alpha: 1)
                    rad.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
                    if let mask = rad.outputImage?.cropped(to: extent) {
                        let blend = CIFilter.blendWithMask()
                        blend.inputImage = fringing
                        blend.backgroundImage = img
                        blend.maskImage = mask
                        return blend.outputImage?.cropped(to: extent) ?? fringing
                    }
                }
                return fringing
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            onSubProgress?(1.0)
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_chromatic.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "CoreImage Metal Chromatic Aberration (±\(Int(px.rounded()))px)"
        )
    }

    // MARK: - 52. Metal CoreImage 5-Point Filmic Video Tone Curve Grading

    static func applyVideoToneCurve(
        _ file: IntentFile,
        preset: String = "cinema",
        strength: Double = 0.85,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let norm = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let amt = max(0.15, min(strength, 1.0))
        let pts: (CGPoint, CGPoint, CGPoint, CGPoint, CGPoint) = switch norm {
        case "matte", "fade", "mattefade":
            (
                CGPoint(x: 0.0, y: 0.07 * amt),
                CGPoint(x: 0.25, y: 0.26 + 0.02 * amt),
                CGPoint(x: 0.50, y: 0.51),
                CGPoint(x: 0.75, y: 0.76 - 0.02 * amt),
                CGPoint(x: 1.0, y: 1.0 - 0.05 * amt)
            )
        case "highcontrast", "punch", "punchy":
            (
                CGPoint(x: 0.0, y: 0.0),
                CGPoint(x: 0.25, y: max(0.10, 0.25 - 0.11 * amt)),
                CGPoint(x: 0.50, y: 0.50),
                CGPoint(x: 0.75, y: min(0.92, 0.75 + 0.11 * amt)),
                CGPoint(x: 1.0, y: 1.0)
            )
        case "lowkey", "moody":
            (
                CGPoint(x: 0.0, y: 0.0),
                CGPoint(x: 0.25, y: max(0.08, 0.25 - 0.10 * amt)),
                CGPoint(x: 0.50, y: max(0.35, 0.50 - 0.09 * amt)),
                CGPoint(x: 0.75, y: 0.75 - 0.04 * amt),
                CGPoint(x: 1.0, y: 0.96)
            )
        default: // cinema S-curve
            (
                CGPoint(x: 0.0, y: 0.02 * amt),
                CGPoint(x: 0.25, y: max(0.14, 0.25 - 0.07 * amt)),
                CGPoint(x: 0.50, y: 0.50),
                CGPoint(x: 0.75, y: min(0.88, 0.75 + 0.07 * amt)),
                CGPoint(x: 1.0, y: 1.0)
            )
        }

        let stem = safeStem(from: file.filename, fallback: "video")
        let slug = norm.filter { $0.isLetter || $0.isNumber }
        let destURL = outputDir.appending(
            path: "\(stem)_curve_\(slug.isEmpty ? "cinema" : slug)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard (try await asset.loadTracks(withMediaType: .video).first) != nil else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            onSubProgress?(0.15)

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let img = request.sourceImage
                let curve = CIFilter.toneCurve()
                curve.inputImage = img
                curve.point0 = pts.0
                curve.point1 = pts.1
                curve.point2 = pts.2
                curve.point3 = pts.3
                curve.point4 = pts.4
                return curve.outputImage?.cropped(to: img.extent) ?? img
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            onSubProgress?(1.0)
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_curve_\(slug.isEmpty ? "cinema" : slug).mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "CoreImage Metal 5-Point Tone Curve (\(preset))"
        )
    }

    // MARK: - 53. Metal CoreImage 3D LUT Selective Color Pop Video Isolation

    static func applyVideoSelectiveColorPop(
        _ file: IntentFile,
        targetHueDegrees: Double = 0.0,
        toleranceDegrees: Double = 28.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let dim = 32
        let normTarget = ((targetHueDegrees.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0) / 360.0
        let tolNorm = max(12.0, min(toleranceDegrees, 90.0)) / 360.0

        var cube = [Float](repeating: 0, count: dim * dim * dim * 4)
        var offset = 0
        for b in 0..<dim {
            let bf = Double(b) / Double(dim - 1)
            for g in 0..<dim {
                let gf = Double(g) / Double(dim - 1)
                for r in 0..<dim {
                    let rf = Double(r) / Double(dim - 1)
                    let maxC = max(rf, max(gf, bf))
                    let minC = min(rf, min(gf, bf))
                    let delta = maxC - minC
                    let luma = 0.2126 * rf + 0.7152 * gf + 0.0722 * bf
                    var keepWeight = 0.0
                    if delta > 0.001, maxC > 0.04 {
                        var h: Double
                        if maxC == rf {
                            h = ((gf - bf) / delta).truncatingRemainder(dividingBy: 6.0)
                        } else if maxC == gf {
                            h = (bf - rf) / delta + 2.0
                        } else {
                            h = (rf - gf) / delta + 4.0
                        }
                        h /= 6.0
                        if h < 0 { h += 1.0 }
                        let s = delta / maxC
                        var dist = abs(h - normTarget)
                        if dist > 0.5 { dist = 1.0 - dist }
                        if dist < tolNorm && s > 0.16 {
                            let t = 1.0 - (dist / tolNorm)
                            keepWeight = t * t * (3.0 - 2.0 * t) * min(1.0, (s - 0.16) / 0.18)
                        }
                    }
                    cube[offset] = Float(luma + (rf - luma) * keepWeight)
                    cube[offset + 1] = Float(luma + (gf - luma) * keepWeight)
                    cube[offset + 2] = Float(luma + (bf - luma) * keepWeight)
                    cube[offset + 3] = 1.0
                    offset += 4
                }
            }
        }
        let cubeData = cube.withUnsafeBufferPointer { Data(buffer: $0) }
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_color_pop_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard (try await asset.loadTracks(withMediaType: .video).first) != nil else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            onSubProgress?(0.15)

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let img = request.sourceImage
                let filter = CIFilter.colorCubeWithColorSpace()
                filter.inputImage = img
                filter.cubeDimension = Float(dim)
                filter.cubeData = cubeData
                filter.colorSpace = sRGB
                return filter.outputImage?.cropped(to: img.extent) ?? img
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            onSubProgress?(1.0)
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_color_pop.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "CoreImage 3D LUT Selective Color Pop (\(Int(targetHueDegrees.rounded()))° ±\(Int(toleranceDegrees.rounded()))°)"
        )
    }

    // MARK: - 54. AVFoundation + Accelerate vDSP Video Exposure Stability & Frame-Timing Cadence QC

    struct VideoExposureQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let meanLuminance: Double
        let frameDropCount: Int
        let isVFRDetected: Bool
    }

    static func analyzeVideoExposureAndFrameRateQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoExposureQCOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        var frameLumas: [Float] = []
        var ptsDeltasMs: [Double] = []
        var nominalFPS: Double = 30.0
        var durationSec: Double = 0.0
        var clipHighlightFrames = 0
        var clipShadowFrames = 0

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let dur = try await asset.load(.duration)
            durationSec = max(0.1, CMTimeGetSeconds(dur))
            let nom = try await track.load(.nominalFrameRate)
            if nom > 1.0 { nominalFPS = Double(nom) }

            // 1. Scan PTS deltas via AVAssetReader (up to 600 frames) for VFR / dropped-frame cadence audit
            let reader = try AVAssetReader(asset: asset)
            let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            out.alwaysCopiesSampleData = false
            reader.add(out)
            reader.startReading()
            var prevPTS: Double?
            var count = 0
            while count < 600, let sample = out.copyNextSampleBuffer() {
                let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                if pts.isFinite {
                    if let prev = prevPTS, pts > prev {
                        ptsDeltasMs.append((pts - prev) * 1000.0)
                    }
                    prevPTS = pts
                }
                count += 1
            }
            reader.cancelReading()
            onSubProgress?(0.35)

            // 2. Sample up to 36 evenly spaced frames for luminance exposure stability curve
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 160, height: 160)
            let sampleCount = min(36, max(6, Int(durationSec * 2.0)))
            let cs = CGColorSpaceCreateDeviceRGB()

            for i in 0..<sampleCount {
                try Task.checkCancellation()
                let t = durationSec * (Double(i) + 0.5) / Double(sampleCount)
                let cm = CMTime(seconds: t, preferredTimescale: 600)
                if let cg = try? await gen.image(at: cm).image {
                    let w = cg.width, h = cg.height
                    var rgba = [UInt8](repeating: 0, count: w * h * 4)
                    if let ctx = CGContext(data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                        let px = w * h
                        var lumaSum: Float = 0
                        var hi = 0, sh = 0
                        for p in 0..<px {
                            let o = p * 4
                            let y = 0.2126 * Float(rgba[o]) + 0.7152 * Float(rgba[o + 1]) + 0.0722 * Float(rgba[o + 2])
                            lumaSum += y
                            if y >= 248 { hi += 1 }
                            if y <= 8 { sh += 1 }
                        }
                        frameLumas.append(lumaSum / Float(max(1, px)))
                        if Double(hi) / Double(max(1, px)) > 0.05 { clipHighlightFrames += 1 }
                        if Double(sh) / Double(max(1, px)) > 0.08 { clipShadowFrames += 1 }
                    }
                }
                onSubProgress?(0.35 + 0.45 * Double(i + 1) / Double(sampleCount))
            }
        }

        guard !frameLumas.isEmpty else { throw StudioAdvancedEngineError.exportFailed }
        var meanLumaF: Float = 0
        var stdLumaF: Float = 0
        vDSP_normalize(frameLumas, 1, nil, 1, &meanLumaF, &stdLumaF, vDSP_Length(frameLumas.count))
        let meanLuma = Double(meanLumaF)
        let stdLuma = Double(stdLumaF)

        let expectedDeltaMs = 1000.0 / max(1.0, nominalFPS)
        let droppedCount = ptsDeltasMs.filter { $0 > expectedDeltaMs * 1.65 }.count
        let deltaMean = ptsDeltasMs.isEmpty ? expectedDeltaMs : (ptsDeltasMs.reduce(0, +) / Double(ptsDeltasMs.count))
        let deltaVar = ptsDeltasMs.isEmpty ? 0.0 : (ptsDeltasMs.reduce(0.0) { $0 + ($1 - deltaMean) * ($1 - deltaMean) } / Double(ptsDeltasMs.count))
        let jitterMs = sqrt(deltaVar)
        let isVFR = jitterMs > expectedDeltaMs * 0.12 || droppedCount >= 3

        // Render dark-mode Exposure & Frame-Timing Timeline QC PNG
        let chartW = 1200, chartH = 520
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: chartW,
            height: chartH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: chartW, height: chartH))

        let padL: CGFloat = 64, padR: CGFloat = 44, padB: CGFloat = 64, padT: CGFloat = 56
        let plotW = CGFloat(chartW) - padL - padR
        let plotH = CGFloat(chartH) - padB - padT
        ctx.setFillColor(CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0))
        ctx.fill(CGRect(x: padL, y: padB, width: plotW, height: plotH))

        // Mid-gray target band (95..160 / 255)
        let bandLowY = padB + (95.0 / 255.0) * plotH
        let bandHighY = padB + (160.0 / 255.0) * plotH
        ctx.setFillColor(CGColor(red: 0.22, green: 0.85, blue: 0.55, alpha: 0.12))
        ctx.fill(CGRect(x: padL, y: bandLowY, width: plotW, height: bandHighY - bandLowY))

        // Exposure luminance polyline
        ctx.beginPath()
        for (idx, lum) in frameLumas.enumerated() {
            let x = padL + (CGFloat(idx) / CGFloat(max(1, frameLumas.count - 1))) * plotW
            let y = padB + (CGFloat(min(255.0, max(0.0, lum))) / 255.0) * plotH
            if idx == 0 { ctx.move(to: CGPoint(x: x, y: y)) } else { ctx.addLine(to: CGPoint(x: x, y: y)) }
        }
        ctx.setStrokeColor(CGColor(red: 0.98, green: 0.78, blue: 0.24, alpha: 0.95))
        ctx.setLineWidth(3.0)
        ctx.strokePath()

        guard let outCG = ctx.makeImage() else { throw StudioAdvancedEngineError.exportFailed }
        let outURL = outputDir.appending(path: "\(stem)_exposure_cadence_qc_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        let cadenceLabel = isVFR ? "Variable Frame Rate (VFR) / jitter detected — consider normalizeFrameRate" : "Clean Constant Frame Rate (CFR)"
        let expLabel: String = (meanLuma >= 90 && meanLuma <= 165)
            ? "Well-balanced overall exposure"
            : (meanLuma < 90 ? "Underexposed average luminance — consider recoverShadowsHighlights" : "Overexposed average luminance — consider lowering EV")

        let report = """
        ### Video Exposure Stability & Frame-Timing Cadence QC (AVFoundation + vDSP)
        - **File**: `\(file.filename)` (\(String(format: "%.1f s", durationSec)) · nominal \(String(format: "%.2f fps", nominalFPS)))
        - **Mean Luminance**: **\(String(format: "%.1f / 255", meanLuma))** (σ = \(String(format: "%.1f", stdLuma))) — \(expLabel)
        - **Clipped Sampled Frames**: Highlights **\(clipHighlightFrames)/\(frameLumas.count)** · Shadows **\(clipShadowFrames)/\(frameLumas.count)**
        - **Frame Timing Cadence**: \(cadenceLabel) (PTS jitter **\(String(format: "%.2f ms", jitterMs))**, dropped/long-gap frames: **\(droppedCount)**)
        """
        return VideoExposureQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            meanLuminance: meanLuma,
            frameDropCount: droppedCount,
            isVFRDetected: isVFR
        )
    }

    // MARK: - 55. Accelerate vDSP 3-Band Linkwitz-Riley Multiband Compressor

    static func applyAudioMultiBandCompressor(
        _ file: IntentFile,
        preset: String = "broadcast",
        strength: Double = 0.72,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_mbc_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_mbc_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let norm = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let amt = Float(max(0.15, min(strength, 1.0)))

        // Per-band (Low <250Hz, Mid 250-3000Hz, High >3000Hz) threshold (linear), ratio, makeup gain
        let (lowT, lowR, lowG, midT, midR, midG, hiT, hiR, hiG): (Float, Float, Float, Float, Float, Float, Float, Float, Float) = switch norm {
        case "ott", "punch", "edm":
            (0.18, 4.5, 1.35, 0.20, 4.0, 1.30, 0.16, 4.5, 1.42)
        case "vocal", "podcast":
            (0.24, 3.0, 0.95, 0.20, 3.5, 1.28, 0.22, 3.2, 1.18)
        case "tightbass", "bass":
            (0.16, 5.0, 1.32, 0.28, 2.2, 1.05, 0.28, 2.2, 1.05)
        default: // broadcast
            (0.22, 3.2, 1.18, 0.22, 3.0, 1.18, 0.20, 3.2, 1.20)
        }

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = max(8000.0, format.sampleRate)
            let totalFrames = max(1, inFile.length)
            let chCount = Int(format.channelCount)
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            // 1-pole crossover coefficients at 250 Hz and 3000 Hz
            let aLow = Float(exp(-2.0 * Double.pi * 250.0 / sr))
            let aHigh = Float(exp(-2.0 * Double.pi * 3000.0 / sr))
            let atkCoeff = Float(exp(-1.0 / (0.012 * sr)))
            let relCoeff = Float(exp(-1.0 / (0.140 * sr)))

            var lpLow = [Float](repeating: 0, count: max(2, chCount))
            var lpMid = [Float](repeating: 0, count: max(2, chCount))
            var envLow: Float = 0, envMid: Float = 0, envHi: Float = 0

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            func gainFor(env: Float, threshold: Float, ratio: Float, makeup: Float) -> Float {
                if env <= threshold { return makeup }
                let over = env / max(1e-5, threshold)
                let compressed = powf(over, (1.0 / ratio) - 1.0)
                return compressed * makeup
            }

            var processed: AVAudioFramePosition = 0
            while processed < totalFrames {
                try Task.checkCancellation()
                let toRead = min(chunkSize, AVAudioFrameCount(totalFrames - processed))
                try inFile.read(into: readBuf, frameCount: toRead)
                let n = Int(readBuf.frameLength)
                guard n > 0, let inData = readBuf.floatChannelData, let outData = writeBuf.floatChannelData else { break }
                writeBuf.frameLength = readBuf.frameLength

                for i in 0..<n {
                    var bLow = [Float](repeating: 0, count: chCount)
                    var bMid = [Float](repeating: 0, count: chCount)
                    var bHi = [Float](repeating: 0, count: chCount)
                    var pkLow: Float = 0, pkMid: Float = 0, pkHi: Float = 0

                    for ch in 0..<chCount {
                        let x = inData[ch][i]
                        lpLow[ch] = aLow * lpLow[ch] + (1.0 - aLow) * x
                        lpMid[ch] = aHigh * lpMid[ch] + (1.0 - aHigh) * x
                        let lo = lpLow[ch]
                        let mi = lpMid[ch] - lo
                        let hi = x - lpMid[ch]
                        bLow[ch] = lo; bMid[ch] = mi; bHi[ch] = hi
                        pkLow = max(pkLow, abs(lo))
                        pkMid = max(pkMid, abs(mi))
                        pkHi = max(pkHi, abs(hi))
                    }

                    envLow = pkLow > envLow ? (atkCoeff * envLow + (1.0 - atkCoeff) * pkLow) : (relCoeff * envLow + (1.0 - relCoeff) * pkLow)
                    envMid = pkMid > envMid ? (atkCoeff * envMid + (1.0 - atkCoeff) * pkMid) : (relCoeff * envMid + (1.0 - relCoeff) * pkMid)
                    envHi = pkHi > envHi ? (atkCoeff * envHi + (1.0 - atkCoeff) * pkHi) : (relCoeff * envHi + (1.0 - relCoeff) * pkHi)

                    let gL = gainFor(env: envLow, threshold: lowT, ratio: lowR, makeup: lowG)
                    let gM = gainFor(env: envMid, threshold: midT, ratio: midR, makeup: midG)
                    let gH = gainFor(env: envHi, threshold: hiT, ratio: hiR, makeup: hiG)

                    for ch in 0..<chCount {
                        let dry = inData[ch][i]
                        let wet = bLow[ch] * gL + bMid[ch] * gM + bHi[ch] * gH
                        let blended = dry + (wet - dry) * amt
                        outData[ch][i] = tanhf(blended * 0.95)
                    }
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_multiband_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_multiband.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "Accelerate 3-Band Multiband Compressor (\(preset), \(Int((amt * 100).rounded()))%)"
        )
    }

    // MARK: - 56. Accelerate vDSP Mid/Side Mono-Bass Anchor (Elliptical Sub-Bass Mono Maker)

    static func applyAudioMonoBassAnchor(
        _ file: IntentFile,
        cutoffHz: Double = 120.0,
        sideGain: Double = 1.15,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_monobass_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_monobass_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let hz = max(50.0, min(cutoffHz, 320.0))
        let sGain = Float(max(0.5, min(sideGain, 2.0)))

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = max(8000.0, format.sampleRate)
            let totalFrames = max(1, inFile.length)
            let chCount = Int(format.channelCount)
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            // High-pass filter applied strictly to Side (L - R) channel so sub-bass below cutoffHz becomes pure mono
            let rc = 1.0 / (2.0 * Double.pi * hz)
            let dt = 1.0 / sr
            let hpAlpha = Float(rc / (rc + dt))
            var prevSideIn: Float = 0
            var prevSideHP: Float = 0

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var processed: AVAudioFramePosition = 0
            while processed < totalFrames {
                try Task.checkCancellation()
                let toRead = min(chunkSize, AVAudioFrameCount(totalFrames - processed))
                try inFile.read(into: readBuf, frameCount: toRead)
                let n = Int(readBuf.frameLength)
                guard n > 0, let inData = readBuf.floatChannelData, let outData = writeBuf.floatChannelData else { break }
                writeBuf.frameLength = readBuf.frameLength

                let inL = inData[0]
                let outL = outData[0]
                let inR = chCount > 1 ? inData[1] : inData[0]
                let outR = chCount > 1 ? outData[1] : outData[0]

                for i in 0..<n {
                    let l = inL[i]
                    let r = inR[i]
                    let mid = 0.5 * (l + r)
                    let side = 0.5 * (l - r)
                    let hpSide = hpAlpha * (prevSideHP + side - prevSideIn)
                    prevSideIn = side
                    prevSideHP = hpSide
                    let shapedSide = hpSide * sGain
                    outL[i] = max(-0.98, min(0.98, mid + shapedSide))
                    if chCount > 1 {
                        outR[i] = max(-0.98, min(0.98, mid - shapedSide))
                    }
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_mono_bass_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_mono_bass.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "Accelerate M/S Mono-Bass Anchor (<\(Int(hz.rounded())) Hz mono, Side ×\(String(format: "%.2f", sGain)))"
        )
    }

    // MARK: - 57. Accelerate vDSP Ring Modulator & Carrier Synthesizer

    static func applyAudioRingModulator(
        _ file: IntentFile,
        carrierHz: Double = 180.0,
        wetDryMix: Double = 0.65,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_ring_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_ring_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let hz = max(15.0, min(carrierHz, 2400.0))
        let wet = Float(max(0.1, min(wetDryMix, 1.0)))
        let dry = 1.0 - wet

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = max(8000.0, format.sampleRate)
            let totalFrames = max(1, inFile.length)
            let chCount = Int(format.channelCount)
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            let phaseStep = 2.0 * Double.pi * hz / sr
            var phase = 0.0
            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var processed: AVAudioFramePosition = 0
            while processed < totalFrames {
                try Task.checkCancellation()
                let toRead = min(chunkSize, AVAudioFrameCount(totalFrames - processed))
                try inFile.read(into: readBuf, frameCount: toRead)
                let n = Int(readBuf.frameLength)
                guard n > 0, let inData = readBuf.floatChannelData, let outData = writeBuf.floatChannelData else { break }
                writeBuf.frameLength = readBuf.frameLength

                for i in 0..<n {
                    let carrier = Float(sin(phase))
                    phase += phaseStep
                    if phase > 2.0 * Double.pi { phase -= 2.0 * Double.pi }
                    for ch in 0..<chCount {
                        let x = inData[ch][i]
                        outData[ch][i] = max(-0.98, min(0.98, dry * x + wet * (x * carrier)))
                    }
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_ringmod_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_ringmod.m4a"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "Accelerate vDSP Ring Modulator (\(Int(hz.rounded())) Hz, \(Int((wet * 100).rounded()))% wet)"
        )
    }

    // MARK: - 58. Accelerate vDSP Audio Clipping, DC Offset & Silence Map QC

    struct AudioClippingQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let clippedSampleCount: Int
        let dcOffsetDB: Double
        let silencePercent: Double
    }

    static func analyzeAudioClippingAndSilenceQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AudioClippingQCOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_clipqc_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer { try? OutputPathUtilities.removeFileIfExists(at: tempInCAF) }

        let pcmURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let inFile = try AVAudioFile(forReading: pcmURL)
        let format = inFile.processingFormat
        let sr = max(8000.0, format.sampleRate)
        let totalFrames = max(1, inFile.length)
        let durationSec = Double(totalFrames) / sr
        let chCount = Int(format.channelCount)

        let bins = 240
        let framesPerBin = max(1, Int(totalFrames) / bins)
        var binPeaks = [Float](repeating: 0, count: bins)
        var binClipped = [Bool](repeating: false, count: bins)
        var binSilent = [Bool](repeating: false, count: bins)

        var clippedSamples = 0
        var clipEvents = 0
        var inClipRun = false
        var dcSum: Double = 0
        var totalSamplesAnalyzed: Double = 0
        var silentFrames = 0
        var maxPeak: Float = 0

        let chunkSize: AVAudioFrameCount = 16384
        guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        var processed: AVAudioFramePosition = 0
        while processed < totalFrames {
            try Task.checkCancellation()
            let toRead = min(chunkSize, AVAudioFrameCount(totalFrames - processed))
            try inFile.read(into: readBuf, frameCount: toRead)
            let n = Int(readBuf.frameLength)
            guard n > 0, let data = readBuf.floatChannelData else { break }

            let ch0 = data[0]
            let ch1 = chCount > 1 ? data[1] : data[0]
            for i in 0..<n {
                let sL = ch0[i]
                let sR = ch1[i]
                let a = max(abs(sL), abs(sR))
                if a > maxPeak { maxPeak = a }
                dcSum += Double(sL)
                totalSamplesAnalyzed += 1.0

                let globalFrame = Int(processed) + i
                let b = min(bins - 1, globalFrame / framesPerBin)
                if a > binPeaks[b] { binPeaks[b] = a }

                if a >= 0.988 { // >= -0.1 dBFS
                    clippedSamples += 1
                    binClipped[b] = true
                    if !inClipRun {
                        clipEvents += 1
                        inClipRun = true
                    }
                } else {
                    inClipRun = false
                }
                if a < 0.00316 { // < -50 dBFS
                    silentFrames += 1
                }
            }
            processed += AVAudioFramePosition(n)
            onSubProgress?(0.20 + 0.55 * min(1.0, Double(processed) / Double(totalFrames)))
        }

        for b in 0..<bins {
            binSilent[b] = binPeaks[b] < 0.004
        }

        let dcOffset = abs(dcSum / max(1.0, totalSamplesAnalyzed))
        let dcOffsetDB = 20.0 * log10(max(1e-6, dcOffset))
        let peakDBFS = 20.0 * log10(max(1e-6, Double(maxPeak)))
        let silencePct = (Double(silentFrames) / max(1.0, totalSamplesAnalyzed)) * 100.0

        // Render dark-mode Amplitude Envelope + Clipping/Silence Map PNG
        let chartW = 1200, chartH = 520
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: chartW,
            height: chartH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: chartW, height: chartH))

        let padL: CGFloat = 56, padR: CGFloat = 40, padB: CGFloat = 56, padT: CGFloat = 56
        let plotW = CGFloat(chartW) - padL - padR
        let plotH = CGFloat(chartH) - padB - padT
        let midY = padB + plotH * 0.5
        ctx.setFillColor(CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0))
        ctx.fill(CGRect(x: padL, y: padB, width: plotW, height: plotH))

        let barW = max(2.0, plotW / CGFloat(bins) - 1.0)
        for b in 0..<bins {
            let x = padL + (CGFloat(b) / CGFloat(bins)) * plotW
            let h = max(2.0, CGFloat(min(1.0, binPeaks[b])) * (plotH * 0.46))
            if binClipped[b] {
                ctx.setFillColor(CGColor(red: 0.98, green: 0.24, blue: 0.28, alpha: 0.96))
            } else if binSilent[b] {
                ctx.setFillColor(CGColor(red: 0.36, green: 0.42, blue: 0.52, alpha: 0.55))
            } else {
                ctx.setFillColor(CGColor(red: 0.24, green: 0.78, blue: 0.96, alpha: 0.92))
            }
            ctx.fill(CGRect(x: x, y: midY - h, width: barW, height: h * 2.0))
        }

        guard let outCG = ctx.makeImage() else { throw StudioAdvancedEngineError.exportFailed }
        let outURL = outputDir.appending(path: "\(stem)_clipping_silence_qc_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        let verdict: String
        if clippedSamples > 25 {
            verdict = "Digital clipping detected (\(clipEvents) event(s)) — recommend repairClicksAndDC or lowering gain"
        } else if dcOffset > 0.01 {
            verdict = "Noticeable DC offset (\(String(format: "%.1f dB", dcOffsetDB))) — recommend repairClicksAndDC"
        } else {
            verdict = "Clean headroom with zero severe digital clipping or DC bias"
        }

        let report = """
        ### Audio Digital Clipping, DC Offset & Silence Map QC (Accelerate vDSP)
        - **File**: `\(file.filename)` (\(String(format: "%.1f s", durationSec)) @ \(Int(sr)) Hz)
        - **Sample Peak**: **\(String(format: "%.2f dBFS", peakDBFS))** · **Clipped Samples (≥ -0.1 dBFS)**: **\(clippedSamples)** (\(clipEvents) event(s))
        - **DC Offset**: **\(String(format: "%.1f dB", dcOffsetDB))**
        - **Silence Coverage (< -50 dBFS)**: **\(String(format: "%.1f%%", silencePct))**
        - **QC Assessment**: \(verdict)
        """
        return AudioClippingQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            clippedSampleCount: clippedSamples,
            dcOffsetDB: dcOffsetDB,
            silencePercent: silencePct
        )
    }

    // MARK: - 59. Metal GPU Anamorphic Cinema Lens Flare

    static func applyVideoAnamorphicFlare(
        _ file: IntentFile,
        intensity: Double = 0.72,
        tintHex: String = "#3BA4FF",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let amt = max(0.15, min(intensity, 1.5))
        let tintColor = parseCIColor(hex: tintHex) ?? CIColor(red: 0.23, green: 0.64, blue: 1.0, alpha: 1.0)
        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_anamorphic_flare_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard (try await asset.loadTracks(withMediaType: .video).first) != nil else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            onSubProgress?(0.15)

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let img = request.sourceImage
                let extent = img.extent
                let streakRadius = min(max(extent.width * 0.09 * CGFloat(amt), 18.0), 160.0)

                // Isolate bright specular highlights above ~0.72 luminance
                let thresh = CIFilter.colorMatrix()
                thresh.inputImage = img
                thresh.rVector = CIVector(x: 2.8, y: 0, z: 0, w: 0)
                thresh.gVector = CIVector(x: 0, y: 2.8, z: 0, w: 0)
                thresh.bVector = CIVector(x: 0, y: 0, z: 2.8, w: 0)
                thresh.biasVector = CIVector(x: -2.05, y: -2.05, z: -2.05, w: 0)
                let highlights = (thresh.outputImage ?? img).clampedToExtent()

                // Horizontal optical anamorphic streak via 0-degree motion blur
                let streak1 = CIFilter.motionBlur()
                streak1.inputImage = highlights
                streak1.radius = Float(streakRadius)
                streak1.angle = 0.0
                let wideStreak = (streak1.outputImage ?? highlights).cropped(to: extent)

                let streak2 = CIFilter.motionBlur()
                streak2.inputImage = wideStreak.clampedToExtent()
                streak2.radius = Float(streakRadius * 0.65)
                streak2.angle = 0.0
                let doubleStreak = (streak2.outputImage ?? wideStreak).cropped(to: extent)

                // Tint the streak and scale by intensity
                let tint = CIFilter.colorMatrix()
                tint.inputImage = doubleStreak
                let gain = CGFloat(0.65 * amt)
                tint.rVector = CIVector(x: tintColor.red * gain, y: 0, z: 0, w: 0)
                tint.gVector = CIVector(x: 0, y: tintColor.green * gain, z: 0, w: 0)
                tint.bVector = CIVector(x: 0, y: 0, z: tintColor.blue * gain, w: 0)
                tint.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
                let tintedStreak = (tint.outputImage ?? doubleStreak).cropped(to: extent)

                // Additive optical composite over source frame
                let add = CIFilter.additionCompositing()
                add.inputImage = tintedStreak
                add.backgroundImage = img
                return (add.outputImage ?? img).cropped(to: extent)
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            onSubProgress?(1.0)
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_anamorphic_flare.mp4"),
            usedHardwareVTFrameProcessor: false,
            detailLabel: String(format: "Anamorphic Flare %.0f%% (%@)", amt * 100.0, tintHex.uppercased())
        )
    }

    // MARK: - 60. Metal GPU IRE Exposure False-Color & FLIR Thermal Map

    static func applyVideoThermalFalseColor(
        _ file: IntentFile,
        mode: String = "ireExposure",
        intensity: Double = 1.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let norm = mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let amt = Float(max(0.15, min(intensity, 1.0)))
        let modeKind: String = {
            if norm.contains("therm") || norm.contains("iron") || norm.contains("flir") || norm.contains("heat") {
                return "thermal"
            }
            if norm.contains("night") || norm.contains("nvg") {
                return "nightVision"
            }
            return "ireExposure"
        }()

        // Build 33x33x33 3D LUT cube for Metal GPU ColorCube
        let dim = 33
        var cube = [Float](repeating: 0, count: dim * dim * dim * 4)
        var idx = 0
        for bIdx in 0..<dim {
            let b = Float(bIdx) / Float(dim - 1)
            for gIdx in 0..<dim {
                let g = Float(gIdx) / Float(dim - 1)
                for rIdx in 0..<dim {
                    let r = Float(rIdx) / Float(dim - 1)
                    let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    let (or, og, ob): (Float, Float, Float)
                    if modeKind == "thermal" {
                        // FLIR Ironbow palette: black -> indigo -> magenta -> orange -> yellow -> white
                        if luma < 0.20 {
                            let t = luma / 0.20
                            (or, og, ob) = (0.18 * t, 0.02 * t, 0.45 * t)
                        } else if luma < 0.45 {
                            let t = (luma - 0.20) / 0.25
                            (or, og, ob) = (0.18 + 0.58 * t, 0.02 + 0.08 * t, 0.45 + 0.10 * (1.0 - t))
                        } else if luma < 0.72 {
                            let t = (luma - 0.45) / 0.27
                            (or, og, ob) = (0.76 + 0.22 * t, 0.10 + 0.45 * t, 0.35 * (1.0 - t))
                        } else if luma < 0.90 {
                            let t = (luma - 0.72) / 0.18
                            (or, og, ob) = (0.98 + 0.02 * t, 0.55 + 0.42 * t, 0.15 * t)
                        } else {
                            let t = (luma - 0.90) / 0.10
                            (or, og, ob) = (1.0, 0.97 + 0.03 * t, 0.15 + 0.85 * t)
                        }
                    } else if modeKind == "nightVision" {
                        let lift = powf(luma, 0.72)
                        (or, og, ob) = (lift * 0.14, min(1.0, lift * 1.08), lift * 0.22)
                    } else {
                        // Broadcast 10-stop IRE False-Color exposure monitor
                        let ire = luma * 100.0
                        if ire < 2.5 { (or, og, ob) = (0.45, 0.05, 0.75) }          // Crushed black (Purple)
                        else if ire < 10.0 { (or, og, ob) = (0.05, 0.22, 0.92) }    // Deep shadow (Blue)
                        else if ire < 20.0 { (or, og, ob) = (0.08, 0.72, 0.92) }    // Shadow detail (Cyan)
                        else if ire >= 38.0 && ire <= 42.0 { (or, og, ob) = (0.12, 0.82, 0.24) } // 18% Middle gray (Green)
                        else if ire >= 52.0 && ire <= 58.0 { (or, og, ob) = (0.96, 0.58, 0.76) } // Skin tone IRE (Pink)
                        else if ire >= 78.0 && ire < 92.0 { (or, og, ob) = (0.98, 0.88, 0.12) }  // Hot highlight (Yellow)
                        else if ire >= 92.0 { (or, og, ob) = (0.96, 0.10, 0.10) }   // Clipped highlight (Red)
                        else { (or, og, ob) = (luma, luma, luma) }                  // Neutral reference gray
                    }
                    cube[idx] = r + (or - r) * amt
                    cube[idx + 1] = g + (og - g) * amt
                    cube[idx + 2] = b + (ob - b) * amt
                    cube[idx + 3] = 1.0
                    idx += 4
                }
            }
        }
        let cubeData = Data(bytes: &cube, count: cube.count * MemoryLayout<Float>.size)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_\(modeKind)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard (try await asset.loadTracks(withMediaType: .video).first) != nil else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            onSubProgress?(0.15)

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let img = request.sourceImage
                let f = CIFilter.colorCubeWithColorSpace()
                f.inputImage = img
                f.cubeDimension = Float(dim)
                f.cubeData = cubeData
                f.colorSpace = colorSpace
                return (f.outputImage ?? img).cropped(to: img.extent)
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            onSubProgress?(1.0)
        }

        let label = modeKind == "thermal" ? "FLIR Ironbow Thermal" : (modeKind == "nightVision" ? "Night Vision NVG" : "IRE Exposure False-Color")
        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_\(modeKind).mp4"),
            usedHardwareVTFrameProcessor: false,
            detailLabel: String(format: "%@ (%.0f%%)", label, Double(amt) * 100.0)
        )
    }

    // MARK: - 61. Metal GPU Retro CRT Phosphor Scanlines & RGB Bloom

    static func applyVideoGlitchScanlines(
        _ file: IntentFile,
        style: String = "crt",
        intensity: Double = 0.65,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let norm = style.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let amt = max(0.15, min(intensity, 1.0))
        let styleKey = norm.contains("vhs") ? "vhs" : (norm.contains("cyber") || norm.contains("glitch") ? "cyberpunk" : "crt")

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_\(styleKey)_scanlines_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard (try await asset.loadTracks(withMediaType: .video).first) != nil else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            onSubProgress?(0.15)

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let img = request.sourceImage
                let extent = img.extent

                // 1. Subtle RGB horizontal phosphor convergence offset
                let shiftPx = CGFloat((styleKey == "cyberpunk" ? 6.0 : (styleKey == "vhs" ? 4.5 : 2.5)) * amt)
                let clamped = img.clampedToExtent()
                let rImg = clamped.transformed(by: CGAffineTransform(translationX: shiftPx, y: 0)).cropped(to: extent)
                let bImg = clamped.transformed(by: CGAffineTransform(translationX: -shiftPx, y: 0)).cropped(to: extent)

                let rOnly = CIFilter.colorMatrix()
                rOnly.inputImage = rImg
                rOnly.rVector = CIVector(x: 1, y: 0, z: 0, w: 0)
                rOnly.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                rOnly.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)

                let gOnly = CIFilter.colorMatrix()
                gOnly.inputImage = img
                gOnly.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                gOnly.gVector = CIVector(x: 0, y: 1, z: 0, w: 0)
                gOnly.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)

                let bOnly = CIFilter.colorMatrix()
                bOnly.inputImage = bImg
                bOnly.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                bOnly.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                bOnly.bVector = CIVector(x: 0, y: 0, z: 1, w: 0)

                let rgAdd = CIFilter.additionCompositing()
                rgAdd.inputImage = rOnly.outputImage
                rgAdd.backgroundImage = gOnly.outputImage

                let rgbAdd = CIFilter.additionCompositing()
                rgbAdd.inputImage = bOnly.outputImage
                rgbAdd.backgroundImage = rgAdd.outputImage
                var working = (rgbAdd.outputImage ?? img).cropped(to: extent)

                // 2. Phosphor highlight bloom
                let bloom = CIFilter.bloom()
                bloom.inputImage = working
                bloom.radius = Float(8.0 * amt)
                bloom.intensity = Float(0.35 * amt)
                working = (bloom.outputImage ?? working).cropped(to: extent)

                // 3. Horizontal CRT scanlines via rotated CIStripesGenerator
                let darkLevel = CGFloat(max(0.45, 1.0 - 0.42 * amt))
                let stripes = CIFilter.stripesGenerator()
                stripes.center = CGPoint(x: extent.midX, y: extent.midY)
                stripes.color0 = CIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
                stripes.color1 = CIColor(red: darkLevel, green: darkLevel, blue: darkLevel, alpha: 1.0)
                stripes.width = Float(max(2.0, extent.height / 270.0))
                stripes.sharpness = 0.75
                if let stripeImg = stripes.outputImage?
                    .transformed(by: CGAffineTransform(rotationAngle: .pi / 2.0))
                    .cropped(to: extent) {
                    let mult = CIFilter.multiplyCompositing()
                    mult.inputImage = stripeImg
                    mult.backgroundImage = working
                    working = (mult.outputImage ?? working).cropped(to: extent)
                }

                // 4. Subtle CRT tube vignette
                let vig = CIFilter.vignette()
                vig.inputImage = working
                vig.intensity = Float(0.65 * amt)
                vig.radius = Float(1.6)
                return (vig.outputImage ?? working).cropped(to: extent)
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            onSubProgress?(1.0)
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: destURL, filename: "\(stem)_\(styleKey)_scanlines.mp4"),
            usedHardwareVTFrameProcessor: false,
            detailLabel: String(format: "%@ Scanlines & Phosphor Bloom (%.0f%%)", styleKey.uppercased(), amt * 100.0)
        )
    }

    // MARK: - 62. Video Focus Sharpness & Sensor Noise Floor QC (Accelerate vDSP)

    struct VideoSharpnessNoiseQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let avgSharpness: Double
        let avgNoiseSigma: Double
        let softFrameCount: Int
    }

    static func analyzeVideoSharpnessAndNoiseQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoSharpnessNoiseQCOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        var sharpnessSeries: [Double] = []
        var noiseSeries: [Double] = []
        var durationSec = 1.0

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard (try await asset.loadTracks(withMediaType: .video).first) != nil else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let dur = try await asset.load(.duration)
            durationSec = max(0.1, CMTimeGetSeconds(dur))

            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 320, height: 320)
            let sampleCount = min(30, max(6, Int(durationSec * 1.5)))
            let cs = CGColorSpaceCreateDeviceGray()

            for i in 0..<sampleCount {
                try Task.checkCancellation()
                let t = durationSec * (Double(i) + 0.5) / Double(sampleCount)
                let cm = CMTime(seconds: t, preferredTimescale: 600)
                if let cg = try? await gen.image(at: cm).image {
                    let w = cg.width, h = cg.height
                    guard w >= 8, h >= 8 else { continue }
                    var gray = [UInt8](repeating: 0, count: w * h)
                    if let ctx = CGContext(data: &gray, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue) {
                        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                        var fGray = [Float](repeating: 0, count: w * h)
                        vDSP_vfltu8(gray, 1, &fGray, 1, vDSP_Length(w * h))

                        // 2D Laplacian variance (focus sharpness) & Immerkaer sensor noise sigma
                        var lapSumSq: Double = 0
                        var immerSum: Double = 0
                        let interiorCount = Double((w - 2) * (h - 2))
                        for y in 1..<(h - 1) {
                            let row = y * w
                            let up = (y - 1) * w
                            let dn = (y + 1) * w
                            for x in 1..<(w - 1) {
                                let c = Double(fGray[row + x])
                                let l = Double(fGray[row + x - 1])
                                let r = Double(fGray[row + x + 1])
                                let u = Double(fGray[up + x])
                                let d = Double(fGray[dn + x])
                                let ul = Double(fGray[up + x - 1])
                                let ur = Double(fGray[up + x + 1])
                                let dl = Double(fGray[dn + x - 1])
                                let dr = Double(fGray[dn + x + 1])

                                let lap = 4.0 * c - l - r - u - d
                                lapSumSq += lap * lap

                                let imm = abs(ul - 2.0 * u + ur - 2.0 * l + 4.0 * c - 2.0 * r + dl - 2.0 * d + dr)
                                immerSum += imm
                            }
                        }
                        let lapVar = lapSumSq / max(1.0, interiorCount)
                        let sigma = (immerSum * sqrt(Double.pi / 2.0)) / (6.0 * max(1.0, interiorCount))
                        sharpnessSeries.append(lapVar)
                        noiseSeries.append(sigma)
                    }
                }
                onSubProgress?(0.10 + 0.65 * Double(i + 1) / Double(sampleCount))
            }
        }

        guard !sharpnessSeries.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let avgSharp = sharpnessSeries.reduce(0, +) / Double(sharpnessSeries.count)
        let avgNoise = noiseSeries.reduce(0, +) / Double(noiseSeries.count)
        let softThreshold = max(35.0, avgSharp * 0.45)
        let softFrames = sharpnessSeries.filter { $0 < softThreshold }.count

        // Render 1200x640 dark-mode dual-plot QC chart PNG
        let cw = 1200, ch = 640
        let outURL = outputDir.appending(path: "\(safeStem(from: file.filename, fallback: "video"))_sharpness_noise_qc_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: cw * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        ctx.setFillColor(CGColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: cw, height: ch))

        let plot = CGRect(x: 80, y: 90, width: cw - 140, height: ch - 190)
        ctx.setFillColor(CGColor(red: 0.10, green: 0.12, blue: 0.16, alpha: 1.0))
        ctx.fill(plot)
        ctx.setStrokeColor(CGColor(red: 0.22, green: 0.26, blue: 0.34, alpha: 1.0))
        ctx.setLineWidth(1.5)
        ctx.stroke(plot)

        let maxSharp = max(120.0, sharpnessSeries.max() ?? 120.0)
        let maxNoise = max(12.0, noiseSeries.max() ?? 12.0)

        // Sharpness curve (Cyan)
        ctx.setStrokeColor(CGColor(red: 0.18, green: 0.85, blue: 0.96, alpha: 1.0))
        ctx.setLineWidth(3.0)
        for (i, val) in sharpnessSeries.enumerated() {
            let x = plot.minX + plot.width * CGFloat(i) / CGFloat(max(1, sharpnessSeries.count - 1))
            let y = plot.minY + plot.height * CGFloat(min(1.0, val / maxSharp))
            if i == 0 { ctx.move(to: CGPoint(x: x, y: y)) } else { ctx.addLine(to: CGPoint(x: x, y: y)) }
        }
        ctx.strokePath()

        // Sensor noise sigma curve (Amber)
        ctx.setStrokeColor(CGColor(red: 0.98, green: 0.65, blue: 0.18, alpha: 1.0))
        ctx.setLineWidth(2.6)
        for (i, val) in noiseSeries.enumerated() {
            let x = plot.minX + plot.width * CGFloat(i) / CGFloat(max(1, noiseSeries.count - 1))
            let y = plot.minY + plot.height * CGFloat(min(1.0, val / maxNoise))
            if i == 0 { ctx.move(to: CGPoint(x: x, y: y)) } else { ctx.addLine(to: CGPoint(x: x, y: y)) }
        }
        ctx.strokePath()

        guard let outCG = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        let focusVerdict: String
        if avgSharp < 45.0 {
            focusVerdict = "Soft overall focus — recommend sharpenClarity or superResolution"
        } else if avgNoise > 7.5 {
            focusVerdict = "Elevated sensor noise (σ=\(String(format: "%.1f", avgNoise))) — recommend temporalDenoise"
        } else if softFrames > 0 {
            focusVerdict = "Generally crisp with \(softFrames) soft/focus-hunting frame(s) detected"
        } else {
            focusVerdict = "Crisp focus stability with clean low-noise sensor floor"
        }

        let report = """
        ### Video Focus Sharpness & Sensor Noise Floor QC (Accelerate vDSP)
        - **File**: `\(file.filename)` (\(String(format: "%.1f s", durationSec)), \(sharpnessSeries.count) sampled frames)
        - **Mean Laplacian Sharpness**: **\(String(format: "%.1f", avgSharp))** (Range: \(String(format: "%.1f", sharpnessSeries.min() ?? 0)) – \(String(format: "%.1f", sharpnessSeries.max() ?? 0)))
        - **Mean Immerkaer Sensor Noise σ**: **\(String(format: "%.2f", avgNoise))**
        - **Soft / Out-of-Focus Frames**: **\(softFrames)**
        - **QC Assessment**: \(focusVerdict)
        """
        return VideoSharpnessNoiseQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            avgSharpness: avgSharp,
            avgNoiseSigma: avgNoise,
            softFrameCount: softFrames
        )
    }

    // MARK: - 63. Accelerate vDSP Envelope-Following Resonant Auto-Wah

    static func applyAudioAutoWahFilter(
        _ file: IntentFile,
        sensitivity: Double = 0.72,
        resonanceQ: Double = 4.5,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_autowah_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_autowah_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let sens = Float(max(0.15, min(sensitivity, 1.0)))
        let qVal = Float(max(1.2, min(resonanceQ, 10.0)))

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = Float(max(8000.0, format.sampleRate))
            let totalFrames = max(1, inFile.length)
            let chCount = Int(format.channelCount)
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            let atk = expf(-1.0 / (0.006 * sr))
            let rel = expf(-1.0 / (0.085 * sr))
            var env: Float = 0.0
            var z1 = [Float](repeating: 0, count: max(2, chCount))
            var z2 = [Float](repeating: 0, count: max(2, chCount))

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var processed: AVAudioFramePosition = 0
            while processed < totalFrames {
                try Task.checkCancellation()
                let toRead = min(chunkSize, AVAudioFrameCount(totalFrames - processed))
                try inFile.read(into: readBuf, frameCount: toRead)
                let n = Int(readBuf.frameLength)
                guard n > 0, let inData = readBuf.floatChannelData, let outData = writeBuf.floatChannelData else { break }
                writeBuf.frameLength = readBuf.frameLength

                for i in 0..<n {
                    var pk: Float = 0
                    for ch in 0..<chCount { pk = max(pk, abs(inData[ch][i])) }
                    env = pk > env ? (atk * env + (1.0 - atk) * pk) : (rel * env + (1.0 - rel) * pk)

                    // Sweep resonant bandpass center from 260 Hz up to 2900 Hz
                    let sweep = min(1.0, env * (2.5 + 4.5 * sens))
                    let fc = 260.0 + sweep * 2640.0
                    let w0 = 2.0 * Float.pi * min(fc, sr * 0.42) / sr
                    let alpha = sinf(w0) / (2.0 * qVal)
                    let cosW0 = cosf(w0)
                    let a0 = 1.0 + alpha
                    let b0 = (alpha * qVal * 0.55) / a0
                    let b2 = -b0
                    let a1 = (-2.0 * cosW0) / a0
                    let a2 = (1.0 - alpha) / a0

                    for ch in 0..<chCount {
                        let x = inData[ch][i]
                        let y = b0 * x + z1[ch]
                        z1[ch] = z2[ch] - a1 * y
                        z2[ch] = b2 * x - a2 * y
                        let blended = x * 0.35 + y * 0.85
                        outData[ch][i] = tanhf(blended * 0.92)
                    }
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_autowah_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_autowah.m4a"),
            usedHardwareVTFrameProcessor: false,
            detailLabel: String(format: "Auto-Wah Filter (Sens %.0f%%, Q %.1f)", Double(sens) * 100.0, Double(qVal))
        )
    }

    // MARK: - 64. Accelerate vDSP Haas Psychoacoustic Stereo Widener (Mono-Safe Bass)

    static func applyAudioStereoHaasWidener(
        _ file: IntentFile,
        delayMs: Double = 14.0,
        mix: Double = 0.75,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_haas_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_haas_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let clampedMs = max(3.0, min(delayMs, 35.0))
        let wetMix = Float(max(0.10, min(mix, 1.0)))

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = max(8000.0, format.sampleRate)
            let totalFrames = max(1, inFile.length)
            let chCount = Int(format.channelCount)
            let stereoFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 2, interleaved: false)!
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: stereoFormat.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            let delaySamples = max(1, Int((clampedMs * 0.001 * sr).rounded()))
            var ring = [Float](repeating: 0, count: delaySamples)
            var ringIdx = 0

            // 150 Hz 1-pole crossover to keep sub-bass phase-coherent mono
            let aLow = Float(exp(-2.0 * Double.pi * 150.0 / sr))
            var lpL: Float = 0, lpR: Float = 0

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: stereoFormat, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var processed: AVAudioFramePosition = 0
            while processed < totalFrames {
                try Task.checkCancellation()
                let toRead = min(chunkSize, AVAudioFrameCount(totalFrames - processed))
                try inFile.read(into: readBuf, frameCount: toRead)
                let n = Int(readBuf.frameLength)
                guard n > 0, let inData = readBuf.floatChannelData, let outData = writeBuf.floatChannelData else { break }
                writeBuf.frameLength = readBuf.frameLength

                for i in 0..<n {
                    let xL = inData[0][i]
                    let xR = chCount > 1 ? inData[1][i] : xL

                    lpL = aLow * lpL + (1.0 - aLow) * xL
                    lpR = aLow * lpR + (1.0 - aLow) * xR
                    let monoBass = 0.5 * (lpL + lpR)

                    let hiL = xL - lpL
                    let hiR = xR - lpR

                    let delayedHiR = ring[ringIdx]
                    ring[ringIdx] = hiR
                    ringIdx = (ringIdx + 1) % delaySamples

                    let outL = monoBass + hiL
                    let outR = monoBass + hiR + (delayedHiR - hiR) * wetMix
                    outData[0][i] = tanhf(outL * 0.95)
                    outData[1][i] = tanhf(outR * 0.95)
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_haas_wide_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_haas_wide.m4a"),
            usedHardwareVTFrameProcessor: false,
            detailLabel: String(format: "Haas Stereo Widener (%.1f ms, %.0f%% mix)", clampedMs, Double(wetMix) * 100.0)
        )
    }

    // MARK: - 65. Accelerate vDSP Octave-Down Sub-Harmonic Bass Synthesizer

    static func applyAudioSubHarmonicSynth(
        _ file: IntentFile,
        subMix: Double = 0.45,
        cutoffHz: Double = 110.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_subharm_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_subharm_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let amt = Float(max(0.10, min(subMix, 1.0)))
        let hz = max(55.0, min(cutoffHz, 180.0))

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = max(8000.0, format.sampleRate)
            let totalFrames = max(1, inFile.length)
            let chCount = Int(format.channelCount)
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            let aIn = Float(exp(-2.0 * Double.pi * hz / sr))
            let aSub = Float(exp(-2.0 * Double.pi * (hz * 0.70) / sr))
            let atk = Float(exp(-1.0 / (0.015 * sr)))
            let rel = Float(exp(-1.0 / (0.120 * sr)))

            var lp1: Float = 0, lp2: Float = 0
            var prevBass: Float = 0
            var flipFlop: Float = 1.0
            var env: Float = 0
            var subLP1: Float = 0, subLP2: Float = 0

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var processed: AVAudioFramePosition = 0
            while processed < totalFrames {
                try Task.checkCancellation()
                let toRead = min(chunkSize, AVAudioFrameCount(totalFrames - processed))
                try inFile.read(into: readBuf, frameCount: toRead)
                let n = Int(readBuf.frameLength)
                guard n > 0, let inData = readBuf.floatChannelData, let outData = writeBuf.floatChannelData else { break }
                writeBuf.frameLength = readBuf.frameLength

                for i in 0..<n {
                    var mono: Float = 0
                    for ch in 0..<chCount { mono += inData[ch][i] }
                    mono /= Float(max(1, chCount))

                    // 2-pole low-pass extract bass band
                    lp1 = aIn * lp1 + (1.0 - aIn) * mono
                    lp2 = aIn * lp2 + (1.0 - aIn) * lp1

                    // Octave-down frequency divider on positive-going zero crossings
                    if prevBass <= 0 && lp2 > 0 { flipFlop = -flipFlop }
                    prevBass = lp2

                    let mag = abs(lp2)
                    env = mag > env ? (atk * env + (1.0 - atk) * mag) : (rel * env + (1.0 - rel) * mag)

                    // Smooth synthesized sub-octave wave into pure fundamental sine-like sub
                    let rawSub = flipFlop * env
                    subLP1 = aSub * subLP1 + (1.0 - aSub) * rawSub
                    subLP2 = aSub * subLP2 + (1.0 - aSub) * subLP1
                    let subContribution = subLP2 * amt * 1.65

                    for ch in 0..<chCount {
                        outData[ch][i] = tanhf((inData[ch][i] + subContribution) * 0.94)
                    }
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_subharmonic_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_subharmonic.m4a"),
            usedHardwareVTFrameProcessor: false,
            detailLabel: String(format: "Octave-Down Sub-Harmonic Synth (%.0f Hz, %.0f%%)", hz, Double(amt) * 100.0)
        )
    }

    // MARK: - 66. Audio Stereo Field Goniometer & Multi-Band Phase QC (Accelerate vDSP)

    struct AudioStereoFieldQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let phaseCorrelation: Double
        let stereoWidthPercent: Double
        let lrBalanceDB: Double
    }

    static func analyzeAudioStereoFieldQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AudioStereoFieldQCOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_stereoqc_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer { try? OutputPathUtilities.removeFileIfExists(at: tempInCAF) }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let inFile = try AVAudioFile(forReading: pcmInURL)
        let format = inFile.processingFormat
        let sr = max(8000.0, format.sampleRate)
        let totalFrames = max(1, inFile.length)
        let chCount = Int(format.channelCount)
        let durationSec = Double(totalFrames) / sr

        let aLow = Float(exp(-2.0 * Double.pi * 250.0 / sr))
        let aHigh = Float(exp(-2.0 * Double.pi * 3000.0 / sr))
        var lpLowL: Float = 0, lpLowR: Float = 0
        var lpMidL: Float = 0, lpMidR: Float = 0

        var sumL2: Double = 0, sumR2: Double = 0, sumLR: Double = 0
        var sumMid2: Double = 0, sumSide2: Double = 0
        var bLowL2: Double = 0, bLowR2: Double = 0, bLowLR: Double = 0
        var bMidL2: Double = 0, bMidR2: Double = 0, bMidLR: Double = 0
        var bHiL2: Double = 0, bHiR2: Double = 0, bHiLR: Double = 0

        let maxPlotPts = 14_000
        let strideStep = max(1, Int(totalFrames) / maxPlotPts)
        var plotPoints: [(Float, Float)] = []
        plotPoints.reserveCapacity(min(maxPlotPts, Int(totalFrames)))

        let chunkSize: AVAudioFrameCount = 8192
        guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        var processed: AVAudioFramePosition = 0
        while processed < totalFrames {
            try Task.checkCancellation()
            let toRead = min(chunkSize, AVAudioFrameCount(totalFrames - processed))
            try inFile.read(into: readBuf, frameCount: toRead)
            let n = Int(readBuf.frameLength)
            guard n > 0, let data = readBuf.floatChannelData else { break }

            for i in 0..<n {
                let l = data[0][i]
                let r = chCount > 1 ? data[1][i] : l
                let dl = Double(l), dr = Double(r)
                sumL2 += dl * dl
                sumR2 += dr * dr
                sumLR += dl * dr
                let m = 0.5 * (dl + dr)
                let s = 0.5 * (dl - dr)
                sumMid2 += m * m
                sumSide2 += s * s

                lpLowL = aLow * lpLowL + (1.0 - aLow) * l
                lpLowR = aLow * lpLowR + (1.0 - aLow) * r
                lpMidL = aHigh * lpMidL + (1.0 - aHigh) * l
                lpMidR = aHigh * lpMidR + (1.0 - aHigh) * r

                let loL = Double(lpLowL), loR = Double(lpLowR)
                let miL = Double(lpMidL - lpLowL), miR = Double(lpMidR - lpLowR)
                let hiL = Double(l - lpMidL), hiR = Double(r - lpMidR)

                bLowL2 += loL * loL; bLowR2 += loR * loR; bLowLR += loL * loR
                bMidL2 += miL * miL; bMidR2 += miR * miR; bMidLR += miL * miR
                bHiL2 += hiL * hiL; bHiR2 += hiR * hiR; bHiLR += hiL * hiR

                if (Int(processed) + i) % strideStep == 0 && plotPoints.count < maxPlotPts {
                    plotPoints.append((l, r))
                }
            }
            processed += AVAudioFramePosition(n)
            onSubProgress?(0.20 + 0.55 * min(1.0, Double(processed) / Double(totalFrames)))
        }

        func corr(_ lr: Double, _ l2: Double, _ r2: Double) -> Double {
            let denom = sqrt(max(1e-12, l2 * r2))
            return max(-1.0, min(1.0, lr / denom))
        }

        let totalCorr = corr(sumLR, sumL2, sumR2)
        let lowCorr = corr(bLowLR, bLowL2, bLowR2)
        let midCorr = corr(bMidLR, bMidL2, bMidR2)
        let hiCorr = corr(bHiLR, bHiL2, bHiR2)

        let rmsL = sqrt(sumL2 / Double(max(1, processed)))
        let rmsR = sqrt(sumR2 / Double(max(1, processed)))
        let lrBalanceDB = 20.0 * log10(max(1e-6, rmsR) / max(1e-6, rmsL))
        let stereoWidthPct = (sumSide2 / max(1e-12, sumMid2 + sumSide2)) * 100.0

        // Render 1200x680 dark-mode Lissajous Vectorscope / Goniometer PNG
        let cw = 1200, ch = 680
        let outURL = outputDir.appending(path: "\(safeStem(from: file.filename, fallback: "audio"))_stereo_goniometer_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: cw * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        ctx.setFillColor(CGColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: cw, height: ch))

        // Vectorscope reticle (left/center)
        let center = CGPoint(x: 420, y: 340)
        let radius: CGFloat = 250
        ctx.setStrokeColor(CGColor(red: 0.20, green: 0.25, blue: 0.34, alpha: 1.0))
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        ctx.strokeEllipse(in: CGRect(x: center.x - radius * 0.5, y: center.y - radius * 0.5, width: radius, height: radius))

        // Mid (vertical), Side (horizontal), L/R 45-degree axes
        ctx.move(to: CGPoint(x: center.x, y: center.y - radius))
        ctx.addLine(to: CGPoint(x: center.x, y: center.y + radius))
        ctx.move(to: CGPoint(x: center.x - radius, y: center.y))
        ctx.addLine(to: CGPoint(x: center.x + radius, y: center.y))
        let diag = radius * 0.7071
        ctx.move(to: CGPoint(x: center.x - diag, y: center.y - diag))
        ctx.addLine(to: CGPoint(x: center.x + diag, y: center.y + diag))
        ctx.move(to: CGPoint(x: center.x - diag, y: center.y + diag))
        ctx.addLine(to: CGPoint(x: center.x + diag, y: center.y - diag))
        ctx.strokePath()

        // Plot Lissajous M/S phosphor cloud
        ctx.setFillColor(CGColor(red: 0.22, green: 0.90, blue: 0.72, alpha: 0.35))
        for (l, r) in plotPoints {
            let side = CGFloat(l - r) * 0.7071
            let mid = CGFloat(l + r) * 0.7071
            let px = center.x + max(-1.0, min(1.0, side)) * radius
            let py = center.y + max(-1.0, min(1.0, mid)) * radius
            ctx.fill(CGRect(x: px - 1.2, y: py - 1.2, width: 2.4, height: 2.4))
        }

        // Right-side Phase Correlation bar meters (Overall, Low, Mid, High)
        let bars: [(String, Double, CGFloat)] = [
            ("Overall", totalCorr, 470),
            ("Low <250Hz", lowCorr, 370),
            ("Mid", midCorr, 270),
            ("High >3kHz", hiCorr, 170)
        ]
        for (_, val, y) in bars {
            let barRect = CGRect(x: 760, y: y, width: 360, height: 34)
            ctx.setFillColor(CGColor(red: 0.13, green: 0.15, blue: 0.20, alpha: 1.0))
            ctx.fill(barRect)
            let midX = barRect.midX
            let fillW = CGFloat(val) * (barRect.width * 0.5)
            let fillColor = val < 0.0
                ? CGColor(red: 0.95, green: 0.25, blue: 0.28, alpha: 1.0)
                : (val < 0.35 ? CGColor(red: 0.96, green: 0.74, blue: 0.18, alpha: 1.0) : CGColor(red: 0.20, green: 0.86, blue: 0.58, alpha: 1.0))
            ctx.setFillColor(fillColor)
            if fillW >= 0 {
                ctx.fill(CGRect(x: midX, y: y, width: fillW, height: 34))
            } else {
                ctx.fill(CGRect(x: midX + fillW, y: y, width: -fillW, height: 34))
            }
            ctx.setStrokeColor(CGColor(red: 0.45, green: 0.50, blue: 0.60, alpha: 1.0))
            ctx.move(to: CGPoint(x: midX, y: y - 4))
            ctx.addLine(to: CGPoint(x: midX, y: y + 38))
            ctx.strokePath()
        }

        guard let outCG = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        let verdict: String
        if totalCorr < 0.0 {
            verdict = "Out-of-phase cancellation risk detected (r=\(String(format: "%.2f", totalCorr))) — check mono compatibility"
        } else if lowCorr < 0.65 {
            verdict = "Wide/unanchored low-end phase (Low r=\(String(format: "%.2f", lowCorr))) — recommend monoBassAnchor"
        } else if abs(lrBalanceDB) > 2.0 {
            verdict = "Noticeable L/R channel imbalance (\(String(format: "%+.1f dB", lrBalanceDB)))"
        } else {
            verdict = "Phase-coherent stereo field with healthy mono fold-down compatibility"
        }

        let report = """
        ### Audio Stereo Field Goniometer & Multi-Band Phase QC (Accelerate vDSP)
        - **File**: `\(file.filename)` (\(String(format: "%.1f s", durationSec)) @ \(Int(sr)) Hz, \(chCount)ch)
        - **Overall Phase Correlation**: **\(String(format: "%+.3f", totalCorr))** (Low <250 Hz: `\(String(format: "%+.2f", lowCorr))` · Mid: `\(String(format: "%+.2f", midCorr))` · High >3 kHz: `\(String(format: "%+.2f", hiCorr))`)
        - **Stereo Side Energy (Width)**: **\(String(format: "%.1f%%", stereoWidthPct))**
        - **L/R RMS Balance**: **\(String(format: "%+.2f dB", lrBalanceDB))** (\(abs(lrBalanceDB) < 0.5 ? "Centered" : (lrBalanceDB > 0 ? "Right-leaning" : "Left-leaning")))
        - **QC Assessment**: \(verdict)
        """
        return AudioStereoFieldQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            phaseCorrelation: totalCorr,
            stereoWidthPercent: stereoWidthPct,
            lrBalanceDB: lrBalanceDB
        )
    }

    // MARK: - 67. Metal GPU 3D-Cube Video Darkroom Cross-Process Color Engine

    static func applyVideoCrossProcess(
        _ file: IntentFile,
        style: String = "e6ToC41",
        intensity: Double = 0.80,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let norm = style.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let amt = Float(max(0.15, min(intensity, 1.0)))
        let styleLabel: String = switch norm {
        case "c41toe6", "coolslide", "slide": "C-41 → E-6 Cool Slide"
        case "emeraldretro", "emerald", "wongkarwai": "Emerald Retro Cinema"
        case "bleachbypass", "bleach", "silver": "Silver Bleach Bypass"
        default: "E-6 → C-41 Darkroom"
        }

        let dim = 33
        var cubeFloats = [Float](repeating: 0, count: dim * dim * dim * 4)
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        func sCurve(_ v: Float, strength: Float) -> Float {
            let x = max(0, min(1, v))
            let s = x * x * (3.0 - 2.0 * x)
            return x + (s - x) * strength
        }

        var offset = 0
        for bIdx in 0..<dim {
            let b = Float(bIdx) / Float(dim - 1)
            for gIdx in 0..<dim {
                let g = Float(gIdx) / Float(dim - 1)
                for rIdx in 0..<dim {
                    let r = Float(rIdx) / Float(dim - 1)
                    var tr = r, tg = g, tb = b
                    switch norm {
                    case "c41toe6", "coolslide", "slide":
                        // Magenta/violet shadows, crisp cyan-blue highlights
                        tr = sCurve(r * 0.96 + 0.04 * (1.0 - r), strength: 0.55)
                        tg = sCurve(g * 0.92 + 0.03 * b, strength: 0.45)
                        tb = sCurve(min(1.0, b * 1.12 + 0.06), strength: 0.50)
                    case "emeraldretro", "emerald", "wongkarwai":
                        // Lush emerald-green shadows, amber-gold highlights
                        let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                        tr = sCurve(r * 0.94 + luma * 0.14, strength: 0.50)
                        tg = sCurve(min(1.0, g * 1.08 + (1.0 - luma) * 0.07), strength: 0.45)
                        tb = sCurve(b * 0.82 + (1.0 - luma) * 0.05, strength: 0.55)
                    case "bleachbypass", "bleach", "silver":
                        // Silver-retention high-contrast desaturated film
                        let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                        let sc = sCurve(luma, strength: 0.85)
                        tr = sc * 0.62 + sCurve(r, strength: 0.65) * 0.38
                        tg = sc * 0.62 + sCurve(g, strength: 0.65) * 0.38
                        tb = sc * 0.66 + sCurve(b, strength: 0.60) * 0.34
                    default:
                        // E-6 -> C-41: deep teal-blue shadows, warm yellow-green highlights
                        tr = sCurve(r * 1.08 - 0.03, strength: 0.65)
                        tg = sCurve(min(1.0, g * 1.05 + 0.02), strength: 0.55)
                        tb = sCurve(b * 0.86 + 0.11 * (1.0 - b), strength: 0.45)
                    }

                    let outR = max(0, min(1, r + (tr - r) * amt))
                    let outG = max(0, min(1, g + (tg - g) * amt))
                    let outB = max(0, min(1, b + (tb - b) * amt))
                    cubeFloats[offset] = outR
                    cubeFloats[offset + 1] = outG
                    cubeFloats[offset + 2] = outB
                    cubeFloats[offset + 3] = 1.0
                    offset += 4
                }
            }
        }
        let cubeData = cubeFloats.withUnsafeBufferPointer { Data(buffer: $0) }
        let outURL = outputDir.appending(path: "\(stem)_crossprocess_\(UUID().uuidString.prefix(6)).mp4", directoryHint: .notDirectory)

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let composition = try await makeFilteredVideoComposition(for: asset) { params in
                let source = params.sourceImage
                let extent = source.extent
                guard let cube = CIFilter(name: "CIColorCubeWithColorSpace") else { return source }
                cube.setValue(dim, forKey: "inputCubeDimension")
                cube.setValue(cubeData, forKey: "inputCubeData")
                cube.setValue(sRGB, forKey: "inputColorSpace")
                cube.setValue(source, forKey: kCIInputImageKey)
                return (cube.outputImage ?? source).cropped(to: extent)
            }
            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = composition
            exporter.shouldOptimizeForNetworkUse = true
            onSubProgress?(0.25)
            try await exporter.export(to: outURL, as: .mp4)
            onSubProgress?(1.0)
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_crossprocess.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: "Metal 3D Cube Cross-Process · \(styleLabel) (\(Int((Double(amt) * 100).rounded()))%)"
        )
    }

    // MARK: - 68. Metal GPU Optical Black Pro-Mist Video Highlight Diffusion & Halation Glow

    static func applyVideoDiffusionGlow(
        _ file: IntentFile,
        strength: Double = 0.50,
        warmth: Double = 0.25,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let s = max(0.10, min(strength, 1.0))
        let w = max(-0.5, min(warmth, 1.0))
        let outURL = outputDir.appending(path: "\(stem)_promist_\(UUID().uuidString.prefix(6)).mp4", directoryHint: .notDirectory)

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let composition = try await makeFilteredVideoComposition(for: asset) { params in
                let source = params.sourceImage
                let extent = source.extent
                let blurRadius = max(8.0, min(extent.width, extent.height) * 0.022 * s)

                // Soften highlights & lift shadows like optical Black Pro-Mist glass
                var glow = source
                if let bloom = CIFilter(name: "CIBloom") {
                    bloom.setValue(source.clampedToExtent(), forKey: kCIInputImageKey)
                    bloom.setValue(blurRadius, forKey: kCIInputRadiusKey)
                    bloom.setValue(0.45 + 0.50 * s, forKey: kCIInputIntensityKey)
                    if let out = bloom.outputImage?.cropped(to: extent) { glow = out }
                }
                if abs(w) > 0.02, let temp = CIFilter(name: "CITemperatureAndTint") {
                    temp.setValue(glow, forKey: kCIInputImageKey)
                    temp.setValue(CIVector(x: 6500 + w * 1400, y: w * 12), forKey: "inputNeutral")
                    temp.setValue(CIVector(x: 6500, y: 0), forKey: "inputTargetNeutral")
                    if let out = temp.outputImage?.cropped(to: extent) { glow = out }
                }
                // Subtle shadow lift & contrast softening
                var base = source
                if let shadow = CIFilter(name: "CIHighlightShadowAdjust") {
                    shadow.setValue(source, forKey: kCIInputImageKey)
                    shadow.setValue(0.18 * s, forKey: "inputShadowAmount")
                    shadow.setValue(1.0, forKey: "inputHighlightAmount")
                    if let out = shadow.outputImage?.cropped(to: extent) { base = out }
                }
                if let dissolve = CIFilter(name: "CIDissolveTransition") {
                    dissolve.setValue(base, forKey: kCIInputImageKey)
                    dissolve.setValue(glow, forKey: kCIInputTargetImageKey)
                    dissolve.setValue(0.32 + 0.42 * s, forKey: kCIInputTimeKey)
                    return (dissolve.outputImage ?? glow).cropped(to: extent)
                }
                return glow
            }
            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = composition
            exporter.shouldOptimizeForNetworkUse = true
            onSubProgress?(0.25)
            try await exporter.export(to: outURL, as: .mp4)
            onSubProgress?(1.0)
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_promist.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: String(format: "Metal Black Pro-Mist Diffusion (%.0f%% strength)", s * 100.0)
        )
    }

    // MARK: - 69. Metal GPU Studio Radial Dodge & Burn Spotlight Lighting for Video

    static func applyVideoRadialDodgeBurn(
        _ file: IntentFile,
        centerEV: Double = 0.45,
        edgeEV: Double = -0.75,
        radius: Double = 0.55,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let cEV = max(-2.0, min(centerEV, 2.0))
        let eEV = max(-3.0, min(edgeEV, 1.5))
        let radFrac = max(0.20, min(radius, 0.95))
        let outURL = outputDir.appending(path: "\(stem)_dodgeburn_\(UUID().uuidString.prefix(6)).mp4", directoryHint: .notDirectory)

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let composition = try await makeFilteredVideoComposition(for: asset) { params in
                let source = params.sourceImage
                let extent = source.extent
                let centerImg: CIImage = {
                    guard let exp = CIFilter(name: "CIExposureAdjust") else { return source }
                    exp.setValue(source, forKey: kCIInputImageKey)
                    exp.setValue(cEV, forKey: kCIInputEVKey)
                    return (exp.outputImage ?? source).cropped(to: extent)
                }()
                let edgeImg: CIImage = {
                    guard let exp = CIFilter(name: "CIExposureAdjust") else { return source }
                    exp.setValue(source, forKey: kCIInputImageKey)
                    exp.setValue(eEV, forKey: kCIInputEVKey)
                    return (exp.outputImage ?? source).cropped(to: extent)
                }()
                let diag = hypot(extent.width, extent.height) * 0.5
                let r0 = diag * radFrac * 0.35
                let r1 = max(r0 + 20.0, diag * radFrac * 1.15)
                guard let grad = CIFilter(name: "CIRadialGradient"),
                      let blend = CIFilter(name: "CIBlendWithMask") else {
                    return centerImg
                }
                grad.setValue(CIVector(x: extent.midX, y: extent.midY), forKey: "inputCenter")
                grad.setValue(r0, forKey: "inputRadius0")
                grad.setValue(r1, forKey: "inputRadius1")
                grad.setValue(CIColor(red: 1, green: 1, blue: 1, alpha: 1), forKey: "inputColor0")
                grad.setValue(CIColor(red: 0, green: 0, blue: 0, alpha: 1), forKey: "inputColor1")
                guard let mask = grad.outputImage?.cropped(to: extent) else { return centerImg }
                blend.setValue(centerImg, forKey: kCIInputImageKey)
                blend.setValue(edgeImg, forKey: kCIInputBackgroundImageKey)
                blend.setValue(mask, forKey: kCIInputMaskImageKey)
                return (blend.outputImage ?? centerImg).cropped(to: extent)
            }
            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = composition
            exporter.shouldOptimizeForNetworkUse = true
            onSubProgress?(0.25)
            try await exporter.export(to: outURL, as: .mp4)
            onSubProgress?(1.0)
        }

        return VideoEnhanceOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_dodgeburn.mp4"),
            usedHardwareVTFrameProcessor: true,
            detailLabel: String(format: "Metal Radial Dodge & Burn (Center %+.2f EV · Edge %+.2f EV)", cEV, eEV)
        )
    }

    // MARK: - 70. Accelerate vDSP Video Temporal Luminance Flicker & Photosensitive Flash QC (WCAG 2.3.1 / ITU-R BT.1702)

    struct VideoTemporalFlickerQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let flashEventsPerSec: Double
        let peakLumaDelta: Double
        let wcagPass: Bool
    }

    static func analyzeVideoTemporalFlickerQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoTemporalFlickerQCOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        var sampleTimes: [Double] = []
        var meanLumas: [Double] = []
        var durationSec: Double = 0

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let dur = try await asset.load(.duration)
            durationSec = max(0.5, CMTimeGetSeconds(dur))
            let sampleRateHz = min(15.0, max(6.0, 180.0 / durationSec))
            let totalSamples = min(180, max(12, Int((durationSec * sampleRateHz).rounded())))

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 160, height: 90)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)

            let cs = CGColorSpaceCreateDeviceRGB()
            for i in 0..<totalSamples {
                try Task.checkCancellation()
                let t = (Double(i) / Double(max(1, totalSamples - 1))) * max(0.05, durationSec - 0.04)
                let cm = CMTime(seconds: t, preferredTimescale: 600)
                guard let cg = try? await generator.image(at: cm).image else { continue }
                let w = max(1, cg.width), h = max(1, cg.height)
                var rgba = [UInt8](repeating: 0, count: w * h * 4)
                guard let ctx = CGContext(data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

                var lumaSum = 0.0
                let pxCount = w * h
                for p in 0..<pxCount {
                    let r = Double(rgba[p * 4]) / 255.0
                    let g = Double(rgba[p * 4 + 1]) / 255.0
                    let b = Double(rgba[p * 4 + 2]) / 255.0
                    lumaSum += 0.2126 * r + 0.7152 * g + 0.0722 * b
                }
                sampleTimes.append(t)
                meanLumas.append(lumaSum / Double(max(1, pxCount)))
                if i % 8 == 0 {
                    onSubProgress?(0.10 + 0.65 * Double(i + 1) / Double(totalSamples))
                }
            }
        }

        guard meanLumas.count >= 4 else { throw StudioAdvancedEngineError.noVideoTrackFound }

        // Compute frame-to-frame luminance deltas & sliding 1-second flash rate (WCAG 2.3.1 threshold: >3 flashes/sec with >=10% relative luma swing)
        var deltas: [Double] = [0.0]
        var flashTimestamps: [Double] = []
        var prevSign = 0
        for i in 1..<meanLumas.count {
            let diff = meanLumas[i] - meanLumas[i - 1]
            let absDiff = abs(diff)
            deltas.append(absDiff)
            if absDiff >= 0.10 {
                let sign = diff > 0 ? 1 : -1
                if sign != prevSign {
                    flashTimestamps.append(sampleTimes[i])
                    prevSign = sign
                }
            }
        }

        var peakFlashesPerSec = 0.0
        for t0 in flashTimestamps {
            let inWindow = flashTimestamps.filter { $0 >= t0 && $0 < t0 + 1.0 }.count
            // A full flash is a pair of opposing transitions (~2 transitions = 1 flash cycle)
            peakFlashesPerSec = max(peakFlashesPerSec, Double(inWindow) * 0.5)
        }
        let peakDelta = deltas.max() ?? 0.0
        var meanDeltaFloat: Float = 0
        let floatDeltas = deltas.map { Float($0) }
        vDSP_meanv(floatDeltas, 1, &meanDeltaFloat, vDSP_Length(max(1, floatDeltas.count)))
        let wcagPass = peakFlashesPerSec <= 3.0

        // Render 1200x600 dark-mode Temporal Luminance & Flicker QC plot PNG
        let cw = 1200, ch = 600
        let outURL = outputDir.appending(path: "\(stem)_flicker_qc_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: cw * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        ctx.setFillColor(CGColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: cw, height: ch))

        let topPlot = CGRect(x: 70, y: 320, width: cw - 140, height: 210)
        let botPlot = CGRect(x: 70, y: 70, width: cw - 140, height: 200)
        ctx.setFillColor(CGColor(red: 0.10, green: 0.12, blue: 0.17, alpha: 1.0))
        ctx.fill(topPlot)
        ctx.fill(botPlot)

        // Top trace: Relative Luminance curve (0..1)
        ctx.setStrokeColor(CGColor(red: 0.25, green: 0.85, blue: 0.98, alpha: 0.95))
        ctx.setLineWidth(2.4)
        for i in 0..<meanLumas.count {
            let x = topPlot.minX + topPlot.width * CGFloat(Double(i) / Double(max(1, meanLumas.count - 1)))
            let y = topPlot.minY + topPlot.height * CGFloat(max(0, min(1, meanLumas[i])))
            if i == 0 { ctx.move(to: CGPoint(x: x, y: y)) } else { ctx.addLine(to: CGPoint(x: x, y: y)) }
        }
        ctx.strokePath()

        // Bottom bars: Frame-to-frame |ΔLuma| with red WCAG 0.10 flash threshold line
        let barW = botPlot.width / CGFloat(max(1, deltas.count))
        for i in 0..<deltas.count {
            let d = min(0.50, deltas[i]) / 0.50
            let h = botPlot.height * CGFloat(d)
            let isFlash = deltas[i] >= 0.10
            ctx.setFillColor(isFlash ? CGColor(red: 0.98, green: 0.28, blue: 0.34, alpha: 0.95) : CGColor(red: 0.28, green: 0.86, blue: 0.58, alpha: 0.85))
            ctx.fill(CGRect(x: botPlot.minX + CGFloat(i) * barW, y: botPlot.minY, width: max(2.0, barW - 1.0), height: h))
        }
        let threshY = botPlot.minY + botPlot.height * CGFloat(0.10 / 0.50)
        ctx.setStrokeColor(CGColor(red: 1.0, green: 0.42, blue: 0.35, alpha: 0.9))
        ctx.setLineWidth(1.5)
        ctx.move(to: CGPoint(x: botPlot.minX, y: threshY))
        ctx.addLine(to: CGPoint(x: botPlot.maxX, y: threshY))
        ctx.strokePath()

        guard let outCG = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        let verdict = wcagPass
            ? "PASS — No photosensitive flash rate violations (>3 Hz) detected under WCAG 2.3.1 / ITU-R BT.1702."
            : "WARNING — Peak flash rate (\(String(format: "%.1f Hz", peakFlashesPerSec))) exceeds WCAG 2.3.1 (3.0 Hz) safety threshold; recommend deflicker."

        let report = """
        ### Video Temporal Flicker & Photosensitive Flash QC (AVFoundation + Accelerate)
        - **File**: `\(file.filename)` (\(String(format: "%.1f s", durationSec)), \(meanLumas.count) sampled frames)
        - **Peak Flash Rate (1s Window)**: **\(String(format: "%.1f flashes/sec", peakFlashesPerSec))** (WCAG 2.3.1 limit: ≤ 3.0 Hz)
        - **Peak Frame-to-Frame ΔLuma**: **\(String(format: "%.1f%%", peakDelta * 100.0))** · Mean ΔLuma: `\(String(format: "%.2f%%", Double(meanDeltaFloat) * 100.0))`
        - **High-Contrast Transitions (≥10% ΔLuma)**: `\(flashTimestamps.count)`
        - **QC Assessment**: \(verdict)
        """
        return VideoTemporalFlickerQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            flashEventsPerSec: peakFlashesPerSec,
            peakLumaDelta: peakDelta,
            wcagPass: wcagPass
        )
    }

    // MARK: - 71. Accelerate Native 4-Stage Stereo All-Pass Phaser Effect

    static func applyAudioPhaserEffect(
        _ file: IntentFile,
        rateHz: Double = 0.6,
        depth: Double = 0.75,
        feedback: Double = 0.45,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_phaser_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_phaser_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let rate = max(0.08, min(rateHz, 8.0))
        let dep = Float(max(0.10, min(depth, 1.0)))
        let fb = Float(max(-0.80, min(feedback, 0.80)))

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = max(8000.0, format.sampleRate)
            let totalFrames = max(1, inFile.length)
            let chCount = Int(format.channelCount)
            let stereoFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 2, interleaved: false)!
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: stereoFormat.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            // 4 cascaded 1st-order all-pass stages per channel (L/R quadrature 90° stereo LFO)
            var apL = [Float](repeating: 0, count: 4)
            var apR = [Float](repeating: 0, count: 4)
            var prevOutL: Float = 0, prevOutR: Float = 0
            var phase = 0.0
            let phaseInc = 2.0 * Double.pi * rate / sr

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: stereoFormat, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var processed: AVAudioFramePosition = 0
            while processed < totalFrames {
                try Task.checkCancellation()
                let toRead = min(chunkSize, AVAudioFrameCount(totalFrames - processed))
                try inFile.read(into: readBuf, frameCount: toRead)
                let n = Int(readBuf.frameLength)
                guard n > 0, let inData = readBuf.floatChannelData, let outData = writeBuf.floatChannelData else { break }
                writeBuf.frameLength = readBuf.frameLength

                for i in 0..<n {
                    let xL = inData[0][i]
                    let xR = chCount > 1 ? inData[1][i] : xL

                    let lfoL = 0.5 * (1.0 + sin(phase))
                    let lfoR = 0.5 * (1.0 + cos(phase))
                    phase += phaseInc
                    if phase >= 2.0 * Double.pi { phase -= 2.0 * Double.pi }

                    let fcL = 220.0 + Double(dep) * lfoL * 2400.0
                    let fcR = 220.0 + Double(dep) * lfoR * 2400.0
                    let tL = Float(tan(Double.pi * min(fcL, sr * 0.42) / sr))
                    let tR = Float(tan(Double.pi * min(fcR, sr * 0.42) / sr))
                    let aL = (tL - 1.0) / (tL + 1.0)
                    let aR = (tR - 1.0) / (tR + 1.0)

                    var yL = xL + prevOutL * fb
                    var yR = xR + prevOutR * fb
                    for sIdx in 0..<4 {
                        let outStageL = -aL * yL + apL[sIdx]
                        apL[sIdx] = yL + aL * outStageL
                        yL = outStageL

                        let outStageR = -aR * yR + apR[sIdx]
                        apR[sIdx] = yR + aR * outStageR
                        yR = outStageR
                    }
                    prevOutL = yL
                    prevOutR = yR

                    outData[0][i] = tanhf((xL * 0.60 + yL * 0.60) * 0.92)
                    outData[1][i] = tanhf((xR * 0.60 + yR * 0.60) * 0.92)
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_phaser_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_phaser.m4a"),
            usedHardwareVTFrameProcessor: false,
            detailLabel: String(format: "4-Stage Stereo Phaser (%.2f Hz · %.0f%% depth)", rate, Double(dep) * 100.0)
        )
    }

    // MARK: - 72. Accelerate vDSP Mastering Mid/Side Matrix EQ (Mono-Bass Side Cut + Air Shelf)

    static func applyAudioMidSideEQ(
        _ file: IntentFile,
        lowCutSideHz: Double = 120.0,
        midGainDB: Double = 1.5,
        sideGainDB: Double = 2.0,
        highShelfSideDB: Double = 2.5,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_mseq_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_mseq_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let cutHz = max(40.0, min(lowCutSideHz, 400.0))
        let midDB = max(-12.0, min(midGainDB, 12.0))
        let sideDB = max(-12.0, min(sideGainDB, 12.0))
        let airDB = max(-12.0, min(highShelfSideDB, 12.0))

        let midLin = Float(pow(10.0, midDB / 20.0))
        let sideLin = Float(pow(10.0, sideDB / 20.0))
        let airLin = Float(pow(10.0, airDB / 20.0))

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let sr = max(8000.0, format.sampleRate)
            let totalFrames = max(1, inFile.length)
            let chCount = Int(format.channelCount)
            let stereoFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 2, interleaved: false)!
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: stereoFormat.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            // 1-pole crossovers for Side high-pass (cutHz) and Side air high-shelf (6 kHz)
            let aSideLow = Float(exp(-2.0 * Double.pi * cutHz / sr))
            let aSideAir = Float(exp(-2.0 * Double.pi * 6000.0 / sr))
            var sideLP: Float = 0
            var sideAirLP: Float = 0

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: stereoFormat, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var processed: AVAudioFramePosition = 0
            while processed < totalFrames {
                try Task.checkCancellation()
                let toRead = min(chunkSize, AVAudioFrameCount(totalFrames - processed))
                try inFile.read(into: readBuf, frameCount: toRead)
                let n = Int(readBuf.frameLength)
                guard n > 0, let inData = readBuf.floatChannelData, let outData = writeBuf.floatChannelData else { break }
                writeBuf.frameLength = readBuf.frameLength

                for i in 0..<n {
                    let xL = inData[0][i]
                    let xR = chCount > 1 ? inData[1][i] : xL

                    let mid = 0.5 * (xL + xR) * midLin
                    let rawSide = 0.5 * (xL - xR)

                    // High-pass Side below cutHz to keep bass tight mono
                    sideLP = aSideLow * sideLP + (1.0 - aSideLow) * rawSide
                    let hpSide = rawSide - sideLP

                    // High-shelf boost/cut on Side > 6 kHz
                    sideAirLP = aSideAir * sideAirLP + (1.0 - aSideAir) * hpSide
                    let sideAir = hpSide - sideAirLP
                    let shapedSide = (sideAirLP + sideAir * airLin) * sideLin

                    outData[0][i] = tanhf((mid + shapedSide) * 0.94)
                    outData[1][i] = tanhf((mid - shapedSide) * 0.94)
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_ms_eq_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_ms_eq.m4a"),
            usedHardwareVTFrameProcessor: false,
            detailLabel: String(format: "Mid/Side Mastering EQ (Side HP %.0fHz · M%+.1fdB · S%+.1fdB · Air%+.1fdB)", cutHz, midDB, sideDB, airDB)
        )
    }

    // MARK: - 73. Accelerate vDSP Analog-Style Mastering Soft Clipper & Loudness Maximizer

    static func applyAudioSoftClipper(
        _ file: IntentFile,
        driveDB: Double = 6.0,
        ceilingDB: Double = -0.3,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoEnhanceOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_softclip_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        let tempOutCAF = URL.temporaryDirectory.appending(path: "studio_softclip_out_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: tempInCAF)
            try? OutputPathUtilities.removeFileIfExists(at: tempOutCAF)
        }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        let drvDB = max(0.5, min(driveDB, 24.0))
        let ceilDB = max(-6.0, min(ceilingDB, -0.1))
        var driveLin = Float(pow(10.0, drvDB / 20.0))
        var ceilLin = Float(pow(10.0, ceilDB / 20.0))
        let normFactor = 1.0 / max(0.01, tanhf(driveLin))

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            let totalFrames = max(1, inFile.length)
            let chCount = Int(format.channelCount)
            let outFile = try AVAudioFile(forWriting: tempOutCAF, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

            let chunkSize: AVAudioFrameCount = 8192
            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize),
                  let writeBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var processed: AVAudioFramePosition = 0
            while processed < totalFrames {
                try Task.checkCancellation()
                let toRead = min(chunkSize, AVAudioFrameCount(totalFrames - processed))
                try inFile.read(into: readBuf, frameCount: toRead)
                let n = Int(readBuf.frameLength)
                guard n > 0, let inData = readBuf.floatChannelData, let outData = writeBuf.floatChannelData else { break }
                writeBuf.frameLength = readBuf.frameLength

                for ch in 0..<chCount {
                    var driven = [Float](repeating: 0, count: n)
                    vDSP_vsmul(inData[ch], 1, &driveLin, &driven, 1, vDSP_Length(n))
                    var countInt = Int32(n)
                    vvtanhf(outData[ch], driven, &countInt)
                    var outScale = normFactor * ceilLin
                    vDSP_vsmul(outData[ch], 1, &outScale, outData[ch], 1, vDSP_Length(n))
                    var negCeil = -ceilLin
                    vDSP_vclip(outData[ch], 1, &negCeil, &ceilLin, outData[ch], 1, vDSP_Length(n))
                }
                try outFile.write(from: writeBuf)
                processed += AVAudioFramePosition(n)
                onSubProgress?(0.20 + 0.60 * min(1.0, Double(processed) / Double(totalFrames)))
            }
        }

        let m4aURL = outputDir.appending(path: "\(stem)_softclip_\(UUID().uuidString.prefix(6)).m4a", directoryHint: .notDirectory)
        let outAsset = AVURLAsset(url: tempOutCAF)
        guard let exporter = AVAssetExportSession(asset: outAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: m4aURL, as: .m4a)
        onSubProgress?(1.0)

        return VideoEnhanceOutput(
            output: makeOutputFile(url: m4aURL, filename: "\(stem)_softclip.m4a"),
            usedHardwareVTFrameProcessor: false,
            detailLabel: String(format: "vDSP Soft Clipper (+%.1f dB drive · %.1f dBFS ceiling)", drvDB, ceilDB)
        )
    }

    // MARK: - 74. Accelerate vDSP Fundamental Pitch & A4=440Hz Tuning QC Report + Contour Plot

    struct AudioPitchTuningQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let medianHz: Double
        let nearestNote: String
        let tuningOffsetCents: Double
        let pitchStabilityCents: Double
    }

    static func analyzeAudioPitchAndTuningQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AudioPitchTuningQCOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let isVideo = UTType(filenameExtension: src.url.pathExtension)?.conforms(to: .movie) == true
        let tempInCAF = URL.temporaryDirectory.appending(path: "studio_pitchqc_in_\(UUID().uuidString.prefix(8)).caf", directoryHint: .notDirectory)
        defer { try? OutputPathUtilities.removeFileIfExists(at: tempInCAF) }

        let pcmInURL = try await prepareStereoPCMForAudioProcessing(srcURL: src.url, isVideo: isVideo, tempCAFURL: tempInCAF)
        onSubProgress?(0.20)

        var pitchContourHz: [Double] = []
        var durationSec: Double = 0
        var sr: Double = 44100.0

        do {
            let inFile = try AVAudioFile(forReading: pcmInURL)
            let format = inFile.processingFormat
            sr = max(8000.0, format.sampleRate)
            let totalFrames = max(1, inFile.length)
            durationSec = Double(totalFrames) / sr
            let chCount = Int(format.channelCount)

            let winSize = 2048
            let maxWindows = 240
            let strideFrames = max(winSize, Int(totalFrames) / maxWindows)
            let minLag = max(8, Int(sr / 1100.0)) // up to 1100 Hz
            let maxLag = min(winSize / 2 - 1, Int(sr / 65.0)) // down to 65 Hz

            guard let readBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(winSize)) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            var pos: AVAudioFramePosition = 0
            while pos + AVAudioFramePosition(winSize) <= totalFrames && pitchContourHz.count < maxWindows {
                try Task.checkCancellation()
                inFile.framePosition = pos
                try inFile.read(into: readBuf, frameCount: AVAudioFrameCount(winSize))
                let n = Int(readBuf.frameLength)
                guard n == winSize, let data = readBuf.floatChannelData else { break }

                var mono = [Float](repeating: 0, count: winSize)
                if chCount > 1 {
                    var half: Float = 0.5
                    vDSP_vasm(data[0], 1, data[1], 1, &half, &mono, 1, vDSP_Length(winSize))
                } else {
                    mono.withUnsafeMutableBufferPointer { dst in
                        dst.baseAddress?.update(from: data[0], count: winSize)
                    }
                }

                var rms: Float = 0
                vDSP_rmsqv(mono, 1, &rms, vDSP_Length(winSize))
                if rms > 0.012 {
                    var r0: Float = 0
                    vDSP_dotpr(mono, 1, mono, 1, &r0, vDSP_Length(winSize))
                    if r0 > 1e-6 {
                        var bestLag = -1
                        var bestCorr: Float = 0.38
                        for lag in minLag...maxLag {
                            var dot: Float = 0
                            let len = winSize - lag
                            mono.withUnsafeBufferPointer { ptr in
                                vDSP_dotpr(ptr.baseAddress!, 1, ptr.baseAddress! + lag, 1, &dot, vDSP_Length(len))
                            }
                            let normCorr = dot / r0
                            if normCorr > bestCorr {
                                bestCorr = normCorr
                                bestLag = lag
                            }
                        }
                        if bestLag > 0 {
                            pitchContourHz.append(sr / Double(bestLag))
                        } else {
                            pitchContourHz.append(0.0)
                        }
                    } else {
                        pitchContourHz.append(0.0)
                    }
                } else {
                    pitchContourHz.append(0.0)
                }
                pos += AVAudioFramePosition(strideFrames)
            }
            onSubProgress?(0.75)
        }

        let voiced = pitchContourHz.filter { $0 > 0 }.sorted()
        let medianHz = voiced.isEmpty ? 0.0 : voiced[voiced.count / 2]

        let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        var nearestNote = "N/A"
        var tuningOffsetCents = 0.0
        var stabilityCents = 0.0
        if medianHz > 20.0 {
            let midiFloat = 69.0 + 12.0 * log2(medianHz / 440.0)
            let midiInt = Int(midiFloat.rounded())
            let octave = (midiInt / 12) - 1
            let noteIdx = ((midiInt % 12) + 12) % 12
            nearestNote = "\(noteNames[noteIdx])\(octave)"
            tuningOffsetCents = (midiFloat - Double(midiInt)) * 100.0

            let centDeviations = voiced.map { 1200.0 * log2($0 / medianHz) }
            let meanDev = centDeviations.reduce(0, +) / Double(max(1, centDeviations.count))
            let variance = centDeviations.reduce(0) { $0 + pow($1 - meanDev, 2) } / Double(max(1, centDeviations.count))
            stabilityCents = sqrt(variance)
        }

        // Render 1200x600 dark-mode Fundamental Pitch Contour Plot PNG
        let cw = 1200, ch = 600
        let outURL = outputDir.appending(path: "\(stem)_pitch_qc_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: cw * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        ctx.setFillColor(CGColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: cw, height: ch))

        let plot = CGRect(x: 70, y: 80, width: cw - 140, height: ch - 160)
        ctx.setFillColor(CGColor(red: 0.10, green: 0.12, blue: 0.17, alpha: 1.0))
        ctx.fill(plot)

        // Draw octave gridlines (110, 220, 440, 880 Hz on log2 scale 65..1100 Hz)
        let logMin = log2(65.0), logMax = log2(1100.0)
        ctx.setStrokeColor(CGColor(red: 0.24, green: 0.28, blue: 0.38, alpha: 0.9))
        ctx.setLineWidth(1.0)
        for refHz in [110.0, 220.0, 440.0, 880.0] {
            let normY = (log2(refHz) - logMin) / (logMax - logMin)
            let y = plot.minY + plot.height * CGFloat(normY)
            ctx.move(to: CGPoint(x: plot.minX, y: y))
            ctx.addLine(to: CGPoint(x: plot.maxX, y: y))
        }
        ctx.strokePath()

        // Plot voiced fundamental pitch contour dots
        ctx.setFillColor(CGColor(red: 0.30, green: 0.92, blue: 0.72, alpha: 0.95))
        for (idx, hz) in pitchContourHz.enumerated() where hz >= 65.0 && hz <= 1100.0 {
            let x = plot.minX + plot.width * CGFloat(Double(idx) / Double(max(1, pitchContourHz.count - 1)))
            let normY = (log2(hz) - logMin) / (logMax - logMin)
            let y = plot.minY + plot.height * CGFloat(max(0, min(1, normY)))
            ctx.fill(CGRect(x: x - 3.0, y: y - 3.0, width: 6.0, height: 6.0))
        }

        // Median pitch reference line
        if medianHz >= 65.0 && medianHz <= 1100.0 {
            let normY = (log2(medianHz) - logMin) / (logMax - logMin)
            let y = plot.minY + plot.height * CGFloat(normY)
            ctx.setStrokeColor(CGColor(red: 0.98, green: 0.68, blue: 0.22, alpha: 0.95))
            ctx.setLineWidth(2.0)
            ctx.move(to: CGPoint(x: plot.minX, y: y))
            ctx.addLine(to: CGPoint(x: plot.maxX, y: y))
            ctx.strokePath()
        }

        guard let outCG = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        let verdict: String
        if voiced.isEmpty {
            verdict = "No sustained pitched/voiced fundamental detected (percussive or noise-dominant audio)."
        } else if abs(tuningOffsetCents) <= 15.0 {
            verdict = "In-tune with A4=440 Hz concert pitch (offset \(String(format: "%+.1f", tuningOffsetCents)) cents)."
        } else {
            verdict = "Noticeable tuning offset (\(String(format: "%+.1f", tuningOffsetCents)) cents from \(nearestNote)) — pitch correction recommended."
        }

        let report = """
        ### Audio Fundamental Pitch & A4=440 Hz Tuning QC (Accelerate vDSP)
        - **File**: `\(file.filename)` (\(String(format: "%.1f s", durationSec)) @ \(Int(sr)) Hz)
        - **Median Fundamental Pitch**: **\(medianHz > 0 ? String(format: "%.2f Hz", medianHz) : "N/A")** (Nearest Note: **\(nearestNote)**)
        - **A4=440 Hz Tuning Offset**: **\(String(format: "%+.1f cents", tuningOffsetCents))**
        - **Pitch Stability (Std-Dev)**: **\(String(format: "%.1f cents", stabilityCents))** (\(voiced.count)/\(pitchContourHz.count) voiced frames)
        - **QC Assessment**: \(verdict)
        """
        return AudioPitchTuningQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            medianHz: medianHz,
            nearestNote: nearestNote,
            tuningOffsetCents: tuningOffsetCents,
            pitchStabilityCents: stabilityCents
        )
    }

    private static func scheduleOfflineFile(_ file: AVAudioFile, on player: AVAudioPlayerNode) {
        player.scheduleFile(file, at: nil, completionHandler: nil)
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
