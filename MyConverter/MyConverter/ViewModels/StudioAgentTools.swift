import AppIntents
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import NaturalLanguage
import UniformTypeIdentifiers
#if canImport(FoundationModels)
import FoundationModels
#endif


// MARK: - Tier-1 Core Tools (Unified FFmpeg, Dynamic Toolkit Loader, Inspect, Workspace, Clarification)

#if canImport(FoundationModels)

/// Dynamic toolkit loader tool: lets the on-device model mount or swap specialized Apple native
/// media, document, PDF, speech, and creative tools on demand without keyword hardcoding.
/// Uses FoundationModels 27 native `@SessionProperty` and `DynamicGenerationSchema` derived
/// directly from `StudioCapabilityRegistry` / `StudioMediaDomain` (zero hardcoded domain arrays).
@available(iOS 27.0, macOS 27.0, *)
nonisolated struct StudioActivateToolkitTool: Tool {
    let name = "activateMediaToolkit"
    let context: StudioAgentContext
    let allowedDomainNames: [String]
    let maxActiveDomains: Int
    private let activeDomainQueue = SessionProperty(\.studioActiveDomainQueue)
    private let pendingDomainQueue = SessionProperty(\.studioPendingDomainQueue)
    private let lastToolkitSwapApplied = SessionProperty(\.studioLastToolkitSwapApplied)

    init(context: StudioAgentContext, allowedDomainNames: [String], maxActiveDomains: Int = 2) {
        self.context = context
        self.allowedDomainNames = allowedDomainNames
        self.maxActiveDomains = max(1, min(maxActiveDomains, 3))
    }

    var description: String {
        "Mount 1–\(maxActiveDomains) specialized Studio toolkit domain(s) on demand. Set replaceExisting=true when switching stages, or returnToCore=true to view the Tier-1 menu."
    }

    struct Arguments: ConvertibleFromGeneratedContent, Sendable {
        let domains: [String]
        let replaceExisting: Bool?
        let returnToCore: Bool?

        init(_ content: GeneratedContent) throws {
            self.domains = (try? content.value([String].self, forProperty: "domains")) ?? []
            self.replaceExisting = try? content.value(Bool?.self, forProperty: "replaceExisting")
            self.returnToCore = try? content.value(Bool?.self, forProperty: "returnToCore")
        }
    }

    @Generable
    struct FallbackSchemaArguments {
        @Guide(description: "0 to 3 Studio toolkit domain names to mount (empty when returnToCore is true).", .maximumCount(3))
        var domains: [String]

        @Guide(description: "Set true to replace previously mounted domain(s) when moving to a new pipeline stage.")
        var replaceExisting: Bool?

        @Guide(description: "Set true to unmount Tier-2 domains and return to the Tier-1 domain menu (activateMediaToolkit, manageWorkspaceFiles).")
        var returnToCore: Bool?
    }

    var parameters: GenerationSchema {
        let choices = allowedDomainNames.isEmpty ? StudioMediaDomain.allCases.map(\.rawValue) : allowedDomainNames
        let domainChoiceSchema = DynamicGenerationSchema(
            name: "StudioMediaDomainName",
            description: "Registered Studio toolkit domain name.",
            anyOf: choices
        )
        let domainsArraySchema = DynamicGenerationSchema(
            arrayOf: domainChoiceSchema,
            minimumElements: 0,
            maximumElements: maxActiveDomains
        )
        let boolSchema = DynamicGenerationSchema(type: Bool.self)
        let root = DynamicGenerationSchema(
            name: "ActivateMediaToolkitArguments",
            description: "Mount Studio toolkit domain(s) on demand, or return to the Tier-1 domain menu.",
            properties: [
                .init(name: "domains", description: "1–\(maxActiveDomains) Studio toolkit domain(s) to mount (empty if returnToCore=true).", schema: domainsArraySchema),
                .init(name: "replaceExisting", description: "True to replace mounted domain(s) on stage switch.", schema: boolSchema, isOptional: true),
                .init(name: "returnToCore", description: "True to unmount Tier-2 domains and return to the Tier-1 domain menu.", schema: boolSchema, isOptional: true)
            ]
        )
        if let compiled = try? GenerationSchema(root: root, dependencies: []) {
            return compiled
        }
        return FallbackSchemaArguments.generationSchema
    }

    func call(arguments: Arguments) async throws -> String {
        if arguments.returnToCore == true {
            if activeDomainQueue.wrappedValue.isEmpty {
                pendingDomainQueue.wrappedValue = []
                await context.updateMirroredPendingDomains([])
                lastToolkitSwapApplied.wrappedValue = false
                return "Tier-1 domain menu is already active. Call activateMediaToolkit(domains: [...]) to mount a toolkit."
            }
            activeDomainQueue.wrappedValue = []
            pendingDomainQueue.wrappedValue = []
            await context.updateMirroredPendingDomains([])
            lastToolkitSwapApplied.wrappedValue = true
            return "Returned to the Tier-1 domain menu. Call activateMediaToolkit(domains: [...]) to mount the next toolkit."
        }
        var parsed: [StudioMediaDomain] = []
        var seenParsed = Set<StudioMediaDomain>()
        for raw in arguments.domains {
            if let domain = StudioMediaDomain(rawValue: raw), seenParsed.insert(domain).inserted {
                parsed.append(domain)
            }
        }
        guard !parsed.isEmpty else {
            lastToolkitSwapApplied.wrappedValue = false
            let validList = allowedDomainNames.isEmpty
                ? StudioMediaDomain.allCases.map(\.rawValue).joined(separator: ", ")
                : allowedDomainNames.joined(separator: ", ")
            return await context.markRecoverableToolFailure("No valid domain specified. Choose from: \(validList), or set returnToCore=true.")
        }

        let capped = Array(parsed.prefix(maxActiveDomains))
        let mountedNames = capped.flatMap { domain in
            StudioAgentRunner.buildDomainTools(for: domain, context: context).map(\.name)
        }
        let currentQueue = activeDomainQueue.wrappedValue
        let replaceExisting = arguments.replaceExisting ?? false
        if !replaceExisting,
           let lastRequested = capped.last,
           currentQueue.last == lastRequested,
           capped.allSatisfy({ currentQueue.contains($0) }) {
            lastToolkitSwapApplied.wrappedValue = false
            return "Toolkit domain(s) \(capped.map(\.rawValue).joined(separator: ", ")) are already mounted. Call \(mountedNames.joined(separator: ", ")) directly now."
        }
        var nextQueue = replaceExisting ? [] : currentQueue
        for domain in capped {
            nextQueue.removeAll { $0 == domain }
            nextQueue.append(domain)
        }
        if nextQueue.count > maxActiveDomains {
            nextQueue = Array(nextQueue.suffix(maxActiveDomains))
        }
        var nextPending = replaceExisting ? [] : pendingDomainQueue.wrappedValue.filter { nextQueue.contains($0) }
        for domain in capped {
            nextPending.removeAll { $0 == domain }
            nextPending.append(domain)
        }
        if nextPending.count > maxActiveDomains {
            nextPending = Array(nextPending.suffix(maxActiveDomains))
        }
        activeDomainQueue.wrappedValue = nextQueue
        pendingDomainQueue.wrappedValue = nextPending
        await context.updateMirroredPendingDomains(nextPending)
        lastToolkitSwapApplied.wrappedValue = true
        let stageNote = nextPending.count > 1
            ? " Execute each stage in order — use manageWorkspaceFiles(operation: \"useLatestOutputs\") before chaining onto a newly produced output."
            : " Call the mounted tool(s) next."
        return "Activated toolkit domain(s): \(capped.map(\.rawValue).joined(separator: ", ")). Requested tool(s): \(mountedNames.joined(separator: ", ")). Active domain slots (\(nextQueue.count)/\(maxActiveDomains)): \(nextQueue.map(\.rawValue).joined(separator: ", ")).\(stageNote)"
    }
}

/// Unified FFmpeg + VideoToolbox + ImageIO Transcoder & Filter-Graph Tool.
/// Consolidates basic conversion and advanced multi-input/-map/HDR/subtitle/metadata pipelines
/// into one cohesive schema so complex requests complete in a single pass with minimal token cost.
nonisolated struct StudioTranscodeMediaTool: Tool {
    let name = "transcodeMedia"
    let description = "Universal FFmpeg/VideoToolbox/AudioToolbox/ImageIO transcoder for video, audio, image, or subtitle formats: codecs/copy remux, HDR/SDR, targetSizeMB, quality/bitrate/FPS, trim, filters, maps, subtitles, metadata, cover art. Leave unmentioned fields nil."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Extension without dot (mp4/mov/m4v/mkv/webm/avi/flv/wmv/mxf/3gp/ts/gif/apng/mp3/m4a/m4r/aac/wav/flac/opus/ogg/aiff/caf/ac3/png/jpg/webp/heic/heif/avif/tiff/bmp/srt/vtt/ass).")
        var outputExtension: String

        @Guide(description: "Video codec (h264_videotoolbox, hevc_videotoolbox, prores_videotoolbox, libvpx-vp9, libsvtav1, copy).")
        var videoCodec: String?

        @Guide(description: "Video profile: ProRes (proxy/lt/422/hq/4444) or H.264/HEVC (baseline/main/high/main10).")
        var videoProfile: String?

        @Guide(description: "Audio codec (aac, aac_at, libmp3lame, flac, libopus, alac, alac_at, ac3, pcm_s16le, copy).")
        var audioCodec: String?

        @Guide(description: "Quality 1-100 (higher = better).")
        var quality: Int?

        @Guide(description: "Video bitrate (kbps).")
        var videoBitrateKbps: Int?

        @Guide(description: "Audio bitrate (kbps, e.g. 128, 192, 320).")
        var audioBitrateKbps: Int?

        @Guide(description: "Output FPS (e.g. 24, 30, 60).")
        var frameRate: Double?

        @Guide(description: "Audio sample rate Hz (44100, 48000, 16000).")
        var sampleRateHz: Int?

        @Guide(description: "Audio channels (1 mono, 2 stereo).")
        var audioChannels: Int?

        @Guide(description: "Start offset seconds (-ss).")
        var startSeconds: Double?

        @Guide(description: "Clip duration seconds (-t).")
        var durationSeconds: Double?

        @Guide(description: "FFmpeg -vf filter (e.g. 'scale=1280:-2', 'bwdif', 'hflip').")
        var videoFilter: String?

        @Guide(description: "FFmpeg -af filter (e.g. 'loudnorm', 'volume=1.5').")
        var audioFilter: String?

        @Guide(description: "Multi-input -filter_complex graph (e.g. '[0:v][1:v]overlay=20:20[outv]').")
        var filterComplex: String?

        @Guide(description: "-map selectors (e.g. ['0:v:0', '0:a:1'] or ['0:s:0']).")
        var mapStreams: [String]?

        @Guide(description: "Soft subtitle codec (mov_text, srt, ass, webvtt, copy).")
        var subtitleCodec: String?

        @Guide(description: "3-letter ISO subtitle language (kor, eng, jpn).")
        var subtitleLanguage: String?

        @Guide(description: "Audio sync offset seconds (-itsoffset; + delays, - advances).")
        var audioDelaySeconds: Double?

        @Guide(description: "Subtitle sync offset seconds (-itsoffset).")
        var subtitleDelaySeconds: Double?

        @Guide(description: "Pixel format (e.g. yuv420p, p010le).")
        var pixelFormat: String?

        @Guide(description: "Tone-map HDR to SDR (BT.709 yuv420p).")
        var toneMapHDRToSDR: Bool?

        @Guide(description: "Preserve 10-bit HDR (HEVC Main10 p010le + BT.2020 PQ).")
        var preserveHDR10Bit: Bool?

        @Guide(description: "Strip container metadata (-map_metadata -1).")
        var stripMetadata: Bool?

        @Guide(description: "Metadata tags separated by ';' (e.g. 'title=Song; artist=IU').")
        var metadataTags: String?

        @Guide(description: "Attach image file as album cover art (attached_pic).")
        var attachCoverArt: Bool?

        @Guide(description: "Strip audio (-an).")
        var disableAudio: Bool?

        @Guide(description: "Strip embedded subtitle streams (-sn).")
        var disableSubtitles: Bool?

        @Guide(description: "Target output size in MB (auto-calculates bitrate, e.g. 8, 25).")
        var targetSizeMB: Double?

        @Guide(description: "Preserve alpha channel (ProRes 4444, HEVC alpha, VP9 yuva420p, WebP).")
        var preserveAlpha: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let cleanedExt = arguments.outputExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !cleanedExt.isEmpty else {
            return await context.markRecoverableToolFailure("transcodeMedia requires a non-empty outputExtension (e.g. mp4, mov, m4a, mp3, wav, flac, png, jpg, webp, heic, srt). Specify the desired target format or ask the user.")
        }
        let request = StudioCustomFFmpegRequest(
            outputExtension: cleanedExt,
            videoFilter: arguments.videoFilter,
            audioFilter: arguments.audioFilter,
            filterComplex: arguments.filterComplex,
            mapStreams: arguments.mapStreams,
            videoCodec: arguments.videoCodec,
            videoProfile: arguments.videoProfile,
            audioCodec: arguments.audioCodec,
            subtitleCodec: arguments.subtitleCodec,
            subtitleLanguage: arguments.subtitleLanguage,
            videoBitrateKbps: arguments.videoBitrateKbps,
            audioBitrateKbps: arguments.audioBitrateKbps,
            quality: arguments.quality,
            sampleRateHz: arguments.sampleRateHz,
            audioChannels: arguments.audioChannels,
            frameRate: arguments.frameRate,
            startSeconds: arguments.startSeconds,
            durationSeconds: arguments.durationSeconds,
            audioDelaySeconds: arguments.audioDelaySeconds,
            subtitleDelaySeconds: arguments.subtitleDelaySeconds,
            pixelFormat: arguments.pixelFormat,
            toneMapHDRToSDR: arguments.toneMapHDRToSDR ?? false,
            preserveHDR10Bit: arguments.preserveHDR10Bit ?? false,
            stripMetadata: arguments.stripMetadata ?? false,
            metadataTags: arguments.metadataTags,
            attachCoverArt: arguments.attachCoverArt ?? false,
            disableAudio: arguments.disableAudio ?? false,
            disableSubtitles: arguments.disableSubtitles ?? false,
            targetSizeMB: arguments.targetSizeMB,
            preserveAlpha: arguments.preserveAlpha ?? false
        )
        return try await context.executeCustomFFmpegWithRecovery(request)
    }
}

/// Media Inspection, Stream Indices, SSIM/PSNR Quality, EXIF & Checksum Tool
nonisolated struct StudioMediaInspectTool: Tool {
    let name = "inspectOrCompareMedia"
    let description = "Inspect codecs, HDR, streams, LUFS, scopes, bitrate/GOP, video color/motion/exp/sharp/flicker QC, audio phase/BPM/DR/speech/spec/clip/stereo/pitch QC, photo hist/noise/sharp/comp/harmony/DR/cast QC, blackout/freeze, diff/SSIM, EXIF, tags, compat, SHA-256."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Inspection operation.", .anyOf([
            "inspectBatch", "inspectStreams", "measureLoudnessLUFS", "generateColorScopes",
            "analyzeBitrateProfile", "analyzeVideoMotionQC", "analyzeVideoColorQC", "analyzeVideoExposureQC", "analyzeVideoSharpnessQC", "analyzeVideoFlickerQC",
            "analyzeAudioPhaseQC", "analyzeAudioBPMAndKey", "analyzeAudioDynamicRangeQC", "analyzeAudioSpeechQC", "analyzeAudioSpectralQC", "analyzeAudioClippingQC", "analyzeAudioStereoQC", "analyzeAudioPitchQC",
            "analyzeImageHistogramQC", "analyzePhotoSharpnessGamutQC", "analyzePhotoNoiseQC", "analyzePhotoCompositionQC", "analyzePhotoColorHarmonyQC", "analyzePhotoDynamicRangeQC", "analyzePhotoColorCastQC",
            "detectBlackAndFreezeFrames", "compareImageDiffHeatmap", "compareQualitySSIM", "inspectPhotoEXIF",
            "tagContent", "compareFiles", "checkCompatibility", "computeChecksums"
        ]))
        var operation: String

        @Guide(description: "For checkCompatibility: target format extension (e.g. mp4, webp, flac).")
        var targetFormat: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "inspectStreams":
            action = .inspectStreams
        case "measureLoudnessLUFS":
            action = .measureLoudnessLUFS
        case "generateColorScopes":
            action = .generateColorScopes
        case "analyzeBitrateProfile":
            action = .analyzeVideoBitrateProfile
        case "analyzeVideoMotionQC":
            action = .analyzeVideoMotionAndExposureQC
        case "analyzeVideoColorQC":
            action = .analyzeVideoColorHistogramQC
        case "analyzeVideoExposureQC":
            action = .analyzeVideoExposureQC
        case "analyzeVideoSharpnessQC":
            action = .analyzeVideoSharpnessAndNoiseQC
        case "analyzeVideoFlickerQC":
            action = .analyzeVideoTemporalFlickerQC
        case "analyzeAudioPhaseQC":
            action = .analyzeAudioPhaseAndClipping
        case "analyzeAudioBPMAndKey":
            action = .analyzeAudioBPMAndKey
        case "analyzeAudioDynamicRangeQC":
            action = .analyzeAudioDynamicRangeQC
        case "analyzeAudioSpeechQC":
            action = .analyzeAudioSpeechClarityQC
        case "analyzeAudioSpectralQC":
            action = .analyzeAudioSpectralBalanceQC
        case "analyzeAudioClippingQC":
            action = .analyzeAudioClippingQC
        case "analyzeAudioStereoQC":
            action = .analyzeAudioStereoFieldQC
        case "analyzeAudioPitchQC":
            action = .analyzeAudioPitchAndTuningQC
        case "analyzeImageHistogramQC":
            action = .analyzeImageHistogramQC
        case "analyzePhotoSharpnessGamutQC":
            action = .analyzePhotoSharpnessAndGamutQC
        case "analyzePhotoNoiseQC":
            action = .analyzePhotoNoiseAndExposureQC
        case "analyzePhotoCompositionQC":
            action = .analyzePhotoCompositionQC
        case "analyzePhotoColorHarmonyQC":
            action = .analyzePhotoColorHarmonyQC
        case "analyzePhotoDynamicRangeQC":
            action = .analyzePhotoDynamicRangeQC
        case "analyzePhotoColorCastQC":
            action = .analyzePhotoClippingAndColorCastQC
        case "detectBlackAndFreezeFrames":
            action = .detectVideoBlackAndFreezeFrames(blackDuration: 0.5, freezeDuration: 1.5)
        case "compareImageDiffHeatmap":
            action = .generateImageDiffHeatmap
        case "compareQualitySSIM":
            action = .compareVideoQualitySSIM
        case "inspectPhotoEXIF":
            action = .inspectPhotoEXIF
        case "tagContent":
            action = .tagContentWithAppleIntelligence
        case "compareFiles":
            action = .compareFiles
        case "checkCompatibility":
            guard let fmt = arguments.targetFormat?.trimmingCharacters(in: .whitespacesAndNewlines), !fmt.isEmpty else {
                return await context.markRecoverableToolFailure("checkCompatibility requires a non-empty targetFormat (e.g. mp4, webp, flac, heic). Provide the target format or ask the user.")
            }
            action = .checkCompatibility(targetFormat: fmt)
        case "computeChecksums":
            action = .computeFileChecksums
        case "inspectBatch":
            action = .inspectBatch
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

/// Multi-File Workspace Selector Tool
nonisolated struct StudioWorkspaceFilesTool: Tool {
    let name = "manageWorkspaceFiles"
    let description = "Select active workspace files from the unified pool (original + produced outputs) by index, filename, latest/all/previous outputs, or restore originals."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Workspace file operation.", .anyOf([
            "selectByNames", "selectByIndices", "useLatestOutputs", "useAllProducedOutputs", "restoreOriginalFiles", "usePreviousOutputs"
        ]))
        var operation: String

        @Guide(description: "For selectByNames: exact or partial filenames in the desired order.")
        var filenames: [String]?

        @Guide(description: "For selectByIndices: 1-based file positions in the desired order (e.g. [2] for the second file).")
        var indices: [Int]?
    }

    func call(arguments: Arguments) async throws -> String {
        await context.manageWorkspaceFiles(
            operation: arguments.operation,
            filenames: arguments.filenames,
            indices: arguments.indices
        )
    }
}

/// Interactive Clarification Tool
@available(iOS 27.0, macOS 27.0, *)
nonisolated struct StudioClarificationTool: Tool {
    let name = "askUserClarification"
    let description = "Ask the user 1 brief clarifying question with 2 to 4 concrete clickable options ONLY when a critical detail is genuinely ambiguous (such as which attached file to process, target format, aspect ratio, or language) and cannot be safely inferred. Do NOT call for clear requests."
    let context: StudioAgentContext
    private let clarificationAsked = SessionProperty(\.studioClarificationAsked)

    @Generable
    struct Arguments {
        @Guide(description: "One short, clear clarifying question in the exact same language as the user's prompt.")
        var question: String

        @Guide(description: "2 to 4 concise, ready-to-pick answer options in the user's language.")
        var options: [String]
    }

    func call(arguments: Arguments) async throws -> String {
        clarificationAsked.wrappedValue = true
        return await context.recordClarification(
            question: arguments.question,
            options: arguments.options
        )
    }
}

// MARK: - Tier-2 Dynamically Mounted Apple Native Media Domain Tools

// 1a. Image Transform, Resize, Crop & Cleanup Tool (`imageEdit`)
nonisolated struct StudioImageTransformTool: Tool {
    let name = "transformImages"
    let description = "ImageIO/CoreImage/Metal image transform & cleanup: resize, format convert, crop/pad, perspective keystone, rotate/flip, enhance, 2x/4x upscale, trim, straighten, strip EXIF, edit background, seamless texture, signature, frames, or Base64."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Image transform operation.", .anyOf([
            "resize", "smartCrop", "padToAspectRatio", "correctPerspective", "rotateOrFlip", "applyFilter",
            "proAutoEnhance", "upscaleEnhance", "trimMargins", "straightenHorizon",
            "stripMetadata", "removeBackground", "blurBackground", "replaceBackgroundColor",
            "makeSeamlessTexture", "extractSignature", "extractAnimatedFrames", "toBase64DataURI"
        ]))
        var operation: String

        @Guide(description: "For resize: output format.", .anyOf(["webp", "png", "jpeg", "heic", "avif"]))
        var outputFormat: String?

        @Guide(description: "For resize: target resolution (480p, 720p, 1080p, 1440p, 4K).")
        var resolution: String?

        @Guide(description: "For smartCrop or padToAspectRatio: aspect ratio.", .anyOf(["1:1", "16:9", "9:16", "4:3", "4:5"]))
        var aspectRatio: String?

        @Guide(description: "For padToAspectRatio: fill style (white, black, blur).")
        var padBackgroundStyle: String?

        @Guide(description: "For replaceBackgroundColor: solid hex color (e.g. #FFFFFF).")
        var backgroundHex: String?

        @Guide(description: "For rotateOrFlip: clockwise degrees (90, 180, 270).")
        var rotationDegrees: Int?

        @Guide(description: "For rotateOrFlip: true to flip horizontally.")
        var flipHorizontal: Bool?

        @Guide(description: "For applyFilter: filter style.", .anyOf(["mono", "vivid", "warm", "sepia", "autoEnhance", "blur", "sharpen"]))
        var filterStyle: String?

        @Guide(description: "For upscaleEnhance: scale factor (2 or 4).")
        var upscaleFactor: Int?

        @Guide(description: "For extractAnimatedFrames: max frames to extract (2-36, default 12).")
        var maxFrames: Int?

        @Guide(description: "For removeBackground: true to tightly crop canvas around the isolated subject.")
        var cropToSubject: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "applyFilter":
            let style = StudioImageFilterStyle(rawValue: arguments.filterStyle ?? "") ?? .autoEnhance
            action = .applyImageFilter(style: style)
        case "smartCrop":
            let ratio: SmartCropAspectRatioChoice = switch arguments.aspectRatio {
            case "16:9": .landscape16x9
            case "9:16": .portrait9x16
            case "4:3": .classic4x3
            case "4:5": .social4x5
            default: .square1x1
            }
            action = .smartCrop(aspectRatio: ratio, format: .jpeg)
        case "padToAspectRatio":
            action = .padImagesToAspectRatio(
                aspectRatio: arguments.aspectRatio ?? "1:1",
                backgroundStyle: arguments.padBackgroundStyle ?? "white"
            )
        case "rotateOrFlip":
            action = .rotateOrFlipImages(
                degrees: arguments.rotationDegrees ?? 90,
                flipHorizontal: arguments.flipHorizontal ?? false
            )
        case "stripMetadata":
            let fmt: ThumbnailImageFormatChoice = arguments.outputFormat?.lowercased() == "jpeg" ? .jpeg : .png
            action = .stripMetadata(format: fmt)
        case "proAutoEnhance":
            action = .proAutoEnhanceImages
        case "extractAnimatedFrames":
            action = .extractAnimatedImageFrames(maxFrames: max(2, min(arguments.maxFrames ?? 12, 36)))
        case "upscaleEnhance":
            let factor = Double(arguments.upscaleFactor ?? 2)
            action = .upscaleImages(scaleFactor: max(1.5, min(factor, 4.0)), denoise: true)
        case "trimMargins":
            action = .trimImageMargins
        case "straightenHorizon":
            action = .straightenHorizon
        case "correctPerspective":
            let vTilt = arguments.rotationDegrees.map { max(-0.45, min(Double($0) / 100.0, 0.45)) } ?? 0.18
            let hTilt = (arguments.flipHorizontal == true) ? 0.12 : 0.0
            action = .correctPhotoPerspective(verticalTilt: vTilt, horizontalTilt: hTilt)
        case "removeBackground":
            action = .removeBackground(cropToSubject: arguments.cropToSubject ?? false)
        case "blurBackground":
            action = .blurImageBackground(blurRadius: 18.0)
        case "replaceBackgroundColor":
            action = .replaceImageBackgroundColor(hexColor: arguments.backgroundHex ?? "#FFFFFF")
        case "makeSeamlessTexture":
            action = .makeSeamlessTexture
        case "extractSignature":
            action = .extractSignaturePNG
        case "toBase64DataURI":
            action = .convertImageToBase64DataURI
        case "resize":
            let res = StudioAgentParsing.resolution(from: arguments.resolution) ?? .fhd1080p
            let fmt = ImageOutputFormatChoice(rawValue: arguments.outputFormat?.lowercased() ?? "") ?? .webp
            action = .resizeImages(resolution: res, format: fmt, quality: .high)
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

// 1b. Image Styling, Watermark, Frames & Export Packs Tool (`imageEdit`)
nonisolated struct StudioImageDesignTool: Tool {
    let name = "styleImages"
    let description = "Image styling, framing & packaging: watermarks, App Icon ZIP, favicon.ico, social crop pack, avatar, rounded corners, grid split, frames/mockups, ID photo sheet, stickers, or film date stamp."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Image styling operation.", .anyOf([
            "watermark", "tiledWatermark", "overlayLogo", "createIconSet", "createFaviconICO",
            "socialCropPack", "circularAvatar", "roundedCorners", "gridSplit",
            "polaroidFrame", "borderFrame", "screenshotMockup", "idPhotoSheet",
            "dieCutStickers", "dateStamp"
        ]))
        var operation: String

        @Guide(description: "For watermark, tiledWatermark, polaroidFrame, or dateStamp: text or caption.")
        var captionOrText: String?

        @Guide(description: "For borderFrame: border hex color (e.g. #FFFFFF).")
        var borderHex: String?

        @Guide(description: "For screenshotMockup: visual theme (dark, light, sunset, ocean).")
        var mockupTheme: String?

        @Guide(description: "For circularAvatar: output size in px (128-2048, default 512).")
        var avatarSizePx: Int?

        @Guide(description: "For gridSplit: column count (2-6, default 3).")
        var gridColumns: Int?

        @Guide(description: "For gridSplit: row count (2-6, default 3).")
        var gridRows: Int?

        @Guide(description: "For roundedCorners (2-50, default 12) or borderFrame (1-25, default 6): percentage.")
        var cornerOrBorderPercent: Int?

        @Guide(description: "For dieCutStickers: white outline width in px (4-60, default 18).")
        var stickerBorderPx: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "createIconSet":
            action = .createAppIconSet
        case "createFaviconICO":
            action = .createFaviconICO
        case "watermark":
            guard let text = arguments.captionOrText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return await context.markRecoverableToolFailure("watermark requires non-empty watermark text in captionOrText. Provide the requested text or ask the user.")
            }
            action = .watermarkImages(text: text)
        case "tiledWatermark":
            guard let text = arguments.captionOrText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return await context.markRecoverableToolFailure("tiledWatermark requires non-empty watermark text in captionOrText. Provide the requested text or ask the user.")
            }
            action = .watermarkImagesTiled(text: text)
        case "overlayLogo":
            action = .overlayLogoOnImages(corner: "bottomRight")
        case "socialCropPack":
            action = .generateSocialCropPack
        case "circularAvatar":
            action = .createCircularAvatar(size: max(128, min(arguments.avatarSizePx ?? 512, 2048)))
        case "roundedCorners":
            action = .applyImageRoundedCorners(cornerRadiusPercent: Double(max(2, min(arguments.cornerOrBorderPercent ?? 12, 50))))
        case "gridSplit":
            action = .splitImageIntoGrid(
                columns: max(2, min(arguments.gridColumns ?? 3, 6)),
                rows: max(2, min(arguments.gridRows ?? 3, 6))
            )
        case "polaroidFrame":
            action = .createPolaroidFrame(caption: arguments.captionOrText)
        case "borderFrame":
            action = .createImageBorderFrame(
                borderPercent: Double(max(1, min(arguments.cornerOrBorderPercent ?? 6, 25))),
                colorHex: arguments.borderHex ?? "#FFFFFF"
            )
        case "screenshotMockup":
            action = .createScreenshotMockup(theme: arguments.mockupTheme ?? "dark")
        case "idPhotoSheet":
            action = .createPassportIDPhotoSheet
        case "dieCutStickers":
            action = .createDieCutStickers(borderWidth: max(4, min(arguments.stickerBorderPx ?? 18, 60)))
        case "dateStamp":
            action = .stampPhotoDateOverlay(customDateText: arguments.captionOrText)
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

// 2. Pro Color, Camera RAW, LUT, ICC & Creative Metal Tool (`proColorAndRAW`)
nonisolated struct StudioProColorAndRAWTool: Tool {
    let name = "proColorAndRAW"
    let description = "CoreImage/Metal/ImageIO color, HDR & RAW lab: RAW develop, HDR/focus merge, 3D LUTs, ICC, lens/sharpen/split/hue/Orton/halation/curve/grain/cross-proc/bleach/sunburst/CRT/chromatic/dodge-burn/flare/IR/Pro-Mist/mixer, EXIF edit, bokeh, packshot, palette, SVG."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Pro color/RAW/HDR/Metal operation.", .anyOf([
            "developCameraRAW", "extractAuxiliaryMaps", "convertHDRGainMap", "mergeExposureHDR", "mergeFocusStack",
            "matchColorStyle", "autoWhiteBalance", "recoverShadowsHighlights", "replaceColorHue",
            "correctLensAberration", "sharpenClarity", "splitToning", "ortonGlow", "halationGlow", "toneCurve", "filmGrainVignette", "crossProcess", "bleachBypass", "sunburstFlare", "crtScanlines", "chromaticAberration", "radialDodgeBurn", "anamorphicFlare", "infraredAerochrome", "blackProMist", "channelMixer",
            "dehazeAndClarity", "simulateColorBlindness", "editPhotoMetadata",
            "extractCinematicLUT", "applyColorLUT", "inspectOrConvertICC",
            "dynamicWallpaperHEIC", "computationalLongExposure", "cinematicDepthBokeh",
            "adjustColor", "selectiveColorPop", "studioPortraitBackdrop", "productPackshot",
            "extractColorPalette", "vectorizeToSVG", "duotone", "vintageFilm",
            "tiltShift", "pixelArt", "comicArt", "lineArt"
        ]))
        var operation: String

        @Guide(description: "For developCameraRAW: preset. For convertHDRGainMap: sdr/hdr. For splitToning: '#HighlightHex,#ShadowHex' (e.g. '#FFD28A,#1D4E89'). For simulateColorBlindness: protanopia/deuteranopia/tritanopia/achromatopsia/quadComparison. For editPhotoMetadata: 'copyright=...; artist=...; caption=...; keywords=...; gps=lat,lon'. For inspectOrConvertICC: inspect/convert. For computationalLongExposure: silkWater/lightTrails/crowdRemove. For backdrop/packshot/duotone: style.")
        var styleOrMode: String?

        @Guide(description: "For developCameraRAW/convertHDRGainMap: output format (heic/jpeg/png/avif/tiff). For inspectOrConvertICC: target profile (Display P3, sRGB, Adobe RGB, CMYK).")
        var targetFormatOrProfile: String?

        @Guide(description: "For developCameraRAW: exposure EV (-3.0..+3.0). For applyColorLUT/matchColorStyle/dehazeAndClarity: strength (0.1..1.0). For correctLensAberration: chromatic shift px (0..8). For sharpenClarity: amount (0.1..2.0). For splitToning: balance (-1..1). For cinematicDepthBokeh: blur radius (4..40). For adjustColor: brightness (-0.5..0.5).")
        var primaryValue: Double?

        @Guide(description: "For adjustColor: contrast (0.5..2.0). For correctLensAberration: vignette correction (0..1). For sharpenClarity: radius (0.4..8.0).")
        var contrast: Double?

        @Guide(description: "For adjustColor: saturation (0.0 to 2.0, default 1.0).")
        var saturation: Double?

        @Guide(description: "For extractColorPalette: color count (3-8). For vectorizeToSVG: color layers (2-8). For computationalLongExposure: frame count (6-36).")
        var count: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "developCameraRAW":
            action = .developCameraRAW(
                preset: arguments.styleOrMode ?? "natural",
                exposureEV: max(-3.0, min(arguments.primaryValue ?? 0.0, 3.0)),
                outputFormat: arguments.targetFormatOrProfile ?? "heic"
            )
        case "extractAuxiliaryMaps":
            action = .extractPhotoAuxiliaryMaps
        case "convertHDRGainMap":
            action = .convertHDRGainMapPhoto(
                mode: arguments.styleOrMode ?? "sdr",
                outputFormat: arguments.targetFormatOrProfile ?? "heic"
            )
        case "mergeExposureHDR":
            action = .mergeExposureHDR
        case "mergeFocusStack":
            action = .mergeFocusStack
        case "matchColorStyle":
            let raw = arguments.primaryValue ?? 0.85
            let norm = raw > 1.0 ? (raw / 100.0) : raw
            action = .matchPhotoColorStyle(strength: max(0.1, min(norm, 1.0)))
        case "autoWhiteBalance":
            let raw = arguments.primaryValue ?? 0.85
            let norm = raw > 1.0 ? (raw / 100.0) : raw
            action = .autoWhiteBalancePhoto(strength: max(0.1, min(norm, 1.0)))
        case "recoverShadowsHighlights":
            let rawShadow = arguments.primaryValue ?? 0.45
            let shadowBoost = rawShadow > 1.0 ? (rawShadow / 100.0) : rawShadow
            let rawHighlight = arguments.contrast ?? 0.45
            let highlightRec = rawHighlight > 1.0 ? (rawHighlight / 100.0) : rawHighlight
            action = .recoverPhotoShadowsHighlights(
                shadowBoost: max(0.0, min(shadowBoost, 1.0)),
                highlightRecovery: max(0.0, min(highlightRec, 1.0))
            )
        case "replaceColorHue":
            guard let targetHue = arguments.primaryValue ?? Self.parseHueDegrees(from: arguments.styleOrMode) else {
                return await context.markRecoverableToolFailure("replaceColorHue requires a target color in styleOrMode (e.g. red/blue/green) or hue degrees in primaryValue (0..360). Specify which color to shift or ask the user.")
            }
            let shiftDeg = arguments.contrast ?? 120.0
            let satScale = arguments.saturation ?? 1.05
            action = .replacePhotoColorHue(
                targetHueDegrees: targetHue.truncatingRemainder(dividingBy: 360.0),
                hueShiftDegrees: max(-180.0, min(shiftDeg, 180.0)),
                saturationScale: max(0.2, min(satScale, 2.0))
            )
        case "correctLensAberration":
            let rawVig = arguments.contrast ?? 0.45
            let vig = rawVig > 1.0 ? (rawVig / 100.0) : rawVig
            action = .correctPhotoLensAberration(
                chromaticShiftPx: max(0.0, min(arguments.primaryValue ?? 1.8, 8.0)),
                vignetteCorrection: max(0.0, min(vig, 1.0))
            )
        case "sharpenClarity":
            action = .sharpenPhotoClarity(
                amount: max(0.1, min(arguments.primaryValue ?? 0.55, 2.0)),
                radius: max(0.4, min(arguments.contrast ?? 1.6, 8.0))
            )
        case "ortonGlow":
            let rawStr = arguments.contrast ?? 0.55
            let normStr = rawStr > 1.0 ? (rawStr / 100.0) : rawStr
            action = .applyPhotoOrtonGlow(
                radius: max(4.0, min(arguments.primaryValue ?? 18.0, 60.0)),
                strength: max(0.15, min(normStr, 1.0))
            )
        case "halationGlow":
            let rawInt = arguments.primaryValue ?? 0.6
            let normInt = rawInt > 1.0 ? (rawInt / 100.0) : rawInt
            action = .applyPhotoFilmHalation(
                style: arguments.styleOrMode ?? "cinestill",
                intensity: max(0.15, min(normInt, 1.0))
            )
        case "toneCurve":
            let rawCon = arguments.primaryValue ?? arguments.contrast ?? 0.65
            let normCon = rawCon > 1.0 ? (rawCon / 100.0) : rawCon
            action = .applyPhotoToneCurve(
                preset: arguments.styleOrMode ?? "sCurve",
                contrast: max(0.15, min(normCon, 1.0))
            )
        case "filmGrainVignette":
            let rawInt = arguments.primaryValue ?? 0.6
            let normInt = rawInt > 1.0 ? (rawInt / 100.0) : rawInt
            action = .applyPhotoFilmGrainAndVignette(
                style: arguments.styleOrMode ?? "35mm",
                intensity: max(0.15, min(normInt, 1.0))
            )
        case "crossProcess":
            let rawInt = arguments.primaryValue ?? 0.78
            let normInt = rawInt > 1.0 ? (rawInt / 100.0) : rawInt
            action = .applyPhotoCrossProcess(
                style: arguments.styleOrMode ?? "e6ToC41",
                intensity: max(0.15, min(normInt, 1.0))
            )
        case "chromaticAberration":
            let shiftPx = max(1.0, min(arguments.primaryValue ?? 6.0, 24.0))
            let rawInt = arguments.contrast ?? 0.85
            let normInt = rawInt > 1.0 ? (rawInt / 100.0) : rawInt
            action = .applyPhotoChromaticAberration(
                shiftPx: shiftPx,
                intensity: max(0.15, min(normInt, 1.0))
            )
        case "radialDodgeBurn":
            let centerEV = max(-2.0, min(arguments.primaryValue ?? 0.45, 2.5))
            let edgeEV = max(-3.0, min(arguments.contrast ?? -0.65, 2.0))
            let rawRad = arguments.saturation ?? 0.58
            let normRad = rawRad > 1.0 ? (rawRad / 100.0) : rawRad
            action = .applyPhotoRadialDodgeBurn(
                centerEV: centerEV,
                edgeEV: edgeEV,
                radius: max(0.2, min(normRad, 1.2))
            )
        case "anamorphicFlare":
            let rawInt = arguments.primaryValue ?? 0.72
            let normInt = rawInt > 2.0 ? (rawInt / 100.0) : rawInt
            let tint = (arguments.styleOrMode?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "#3BA4FF"
            action = .applyPhotoAnamorphicFlare(intensity: max(0.15, min(normInt, 1.5)), tintHex: tint)
        case "infraredAerochrome":
            let rawInt = arguments.primaryValue ?? 0.85
            let normInt = rawInt > 1.0 ? (rawInt / 100.0) : rawInt
            action = .applyPhotoInfraredFalseColor(style: arguments.styleOrMode ?? "aerochrome", intensity: max(0.15, min(normInt, 1.0)))
        case "blackProMist":
            let rawStr = arguments.primaryValue ?? 0.55
            let normStr = rawStr > 1.0 ? (rawStr / 100.0) : rawStr
            let warm = max(-0.5, min(arguments.contrast ?? 0.25, 1.0))
            action = .applyPhotoSoftFocusDiffusion(strength: max(0.10, min(normStr, 1.0)), warmth: warm)
        case "bleachBypass":
            let rawInt = arguments.primaryValue ?? 0.75
            let normInt = rawInt > 1.0 ? (rawInt / 100.0) : rawInt
            let cont = max(1.0, min(arguments.contrast ?? 1.35, 2.0))
            action = .applyPhotoBleachBypass(intensity: max(0.15, min(normInt, 1.0)), contrast: cont)
        case "sunburstFlare":
            let rawInt = arguments.primaryValue ?? 0.55
            let normInt = rawInt > 1.0 ? (rawInt / 100.0) : rawInt
            let angle = arguments.contrast ?? 35.0
            action = .applyPhotoSunburstFlare(intensity: max(0.10, min(normInt, 1.0)), angleDegrees: angle)
        case "crtScanlines":
            let rawInt = arguments.primaryValue ?? 0.65
            let normInt = rawInt > 1.0 ? (rawInt / 100.0) : rawInt
            action = .applyPhotoGlitchScanlines(style: arguments.styleOrMode ?? "crt", intensity: max(0.15, min(normInt, 1.0)))
        case "channelMixer":
            action = .applyPhotoChannelMixer(preset: arguments.styleOrMode ?? "bwRedFilter")
        case "splitToning":
            let pair = (arguments.styleOrMode ?? "#FFD28A,#1D4E89")
                .split(whereSeparator: { $0 == "," || $0 == "|" || $0 == "/" })
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let hiHex = pair.first ?? "#FFD28A"
            let shHex = pair.count > 1 ? pair[1] : "#1D4E89"
            action = .applyPhotoSplitToning(
                highlightHex: hiHex,
                shadowHex: shHex,
                balance: max(-1.0, min(arguments.primaryValue ?? 0.0, 1.0))
            )
        case "dehazeAndClarity":
            let raw = arguments.primaryValue ?? 0.65
            let norm = raw > 1.0 ? (raw / 100.0) : raw
            action = .dehazeAndLocalClarity(strength: max(0.15, min(norm, 1.0)))
        case "simulateColorBlindness":
            action = .simulateColorBlindness(mode: arguments.styleOrMode ?? "deuteranopia")
        case "editPhotoMetadata":
            action = .editPhotoMetadataLossless(metadataSpec: arguments.styleOrMode ?? context.originalPrompt)
        case "extractCinematicLUT":
            action = .extractCinematicLUT
        case "applyColorLUT":
            action = .applyColorLUT(intensity: max(0.1, min(arguments.primaryValue ?? 1.0, 1.0)))
        case "inspectOrConvertICC":
            action = .inspectOrConvertICCProfile(
                mode: arguments.styleOrMode ?? "convert",
                targetProfileName: arguments.targetFormatOrProfile ?? "Display P3"
            )
        case "dynamicWallpaperHEIC":
            action = .createDynamicAppearanceWallpaperHEIC
        case "computationalLongExposure":
            action = .createComputationalLongExposure(
                mode: arguments.styleOrMode ?? "silkWater",
                frameCount: max(4, min(arguments.count ?? 18, 48)),
                stabilize: true
            )
        case "cinematicDepthBokeh":
            action = .applyCinematicDepthFocus(blurRadius: max(4.0, min(arguments.primaryValue ?? 18.0, 45.0)))
        case "adjustColor":
            action = .adjustImageColor(
                brightness: max(-0.5, min(arguments.primaryValue ?? 0.0, 0.5)),
                contrast: max(0.4, min(arguments.contrast ?? 1.0, 2.2)),
                saturation: max(0.0, min(arguments.saturation ?? 1.0, 2.2))
            )
        case "selectiveColorPop":
            action = .applySelectiveColorPop
        case "studioPortraitBackdrop":
            action = .applyStudioPortraitBackdrop(style: arguments.styleOrMode ?? "softStudio")
        case "productPackshot":
            action = .generateProductStudioPackshot(style: arguments.styleOrMode ?? "minimal")
        case "extractColorPalette":
            action = .extractColorPalette(colorCount: max(3, min(arguments.count ?? 5, 8)))
        case "vectorizeToSVG":
            action = .vectorizeImageToSVG(colorLayers: max(2, min(arguments.count ?? 4, 8)))
        case "duotone":
            action = .applyImageDuotone(theme: arguments.styleOrMode ?? "sunset")
        case "vintageFilm":
            action = .applyImageVintageFilm
        case "tiltShift":
            action = .applyImageTiltShift
        case "pixelArt":
            action = .applyImagePixelArt
        case "comicArt":
            action = .applyImageComicArt
        case "lineArt":
            action = .createColoringPageLineArt
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }

    private static func parseHueDegrees(from raw: String?) -> Double? {
        guard let lower = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !lower.isEmpty else {
            return nil
        }
        if let direct = Double(lower) { return direct }
        if lower.contains("red") { return 0.0 }
        if lower.contains("orange") { return 30.0 }
        if lower.contains("yellow") { return 60.0 }
        if lower.contains("green") { return 120.0 }
        if lower.contains("cyan") || lower.contains("teal") { return 180.0 }
        if lower.contains("blue") { return 240.0 }
        if lower.contains("purple") || lower.contains("violet") { return 280.0 }
        if lower.contains("magenta") || lower.contains("pink") { return 315.0 }
        return nil
    }
}

// 3. Apple Vision AI Media Tool (`visionMedia`)
nonisolated struct StudioVisionMediaTool: Tool {
    let name = "visionMedia"
    let description = "Apple Vision AI: privacy redaction (faces/PII/EXIF), face portraits, best/similar photo curation, quality & saliency heatmaps, subject cutout, barcode/QR/Wi-Fi cards, document scan, classification, or OCR."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Apple Vision media operation.", .anyOf([
            "privacyShield", "blurFaces", "extractFacePortraits", "redactSensitiveText", "pickBestPhotos",
            "findSimilarPhotos", "analyzePhotoQuality", "analyzeSaliencyHeatmap", "separateSubjects",
            "scanBarcodes", "generateQRCode", "generateBarcode", "createWiFiQRCard",
            "scanDocument", "cleanDocumentScan", "classifyImages", "extractTextOCR"
        ]))
        var operation: String

        @Guide(description: "For privacyShield or blurFaces: true for pixel mosaic, false for Gaussian blur. For cleanDocumentScan: true for crisp monochrome.")
        var toggleOption: Bool?

        @Guide(description: "For redactSensitiveText: optional custom keywords to redact. For generateBarcode: optional symbology in first item (code128, pdf417, aztec).")
        var keywords: [String]?

        @Guide(description: "For generateQRCode or generateBarcode: URL or text to encode. For createWiFiQRCard: 'SSID|password|WPA' (or just SSID for open Wi-Fi).")
        var qrContent: String?

        @Guide(description: "For pickBestPhotos: top photos count (default 3). For extractFacePortraits: avatar size in px (128-2048, default 512).")
        var topCount: Int?

        @Guide(description: "For extractTextOCR on video: optional timestamp in seconds.")
        var timestampSeconds: Double?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "privacyShield":
            action = .createPrivacySafeImages(mosaicFaces: arguments.toggleOption ?? true)
        case "blurFaces":
            action = .blurFacesInImages(mosaic: arguments.toggleOption ?? false)
        case "extractFacePortraits":
            action = .extractFacePortraits(outputSizePx: max(128, min(arguments.topCount ?? 512, 2048)))
        case "redactSensitiveText":
            action = .redactSensitiveText(keywords: arguments.keywords ?? [])
        case "pickBestPhotos":
            action = .pickBestPhotos(topCount: max(1, min(arguments.topCount ?? 3, 12)))
        case "findSimilarPhotos":
            action = .findSimilarPhotos(maxDistance: 0.45)
        case "analyzePhotoQuality":
            action = .analyzePhotoQuality
        case "separateSubjects":
            action = .separateImageSubjects
        case "scanBarcodes":
            action = .scanBarcodes
        case "generateQRCode":
            let qrText = (arguments.qrContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !qrText.isEmpty else {
                return await context.markRecoverableToolFailure("generateQRCode requires a non-empty qrContent string (URL or text to encode).")
            }
            action = .generateQRCode(content: qrText)
        case "generateBarcode":
            let barcodeText = (arguments.qrContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !barcodeText.isEmpty else {
                return await context.markRecoverableToolFailure("generateBarcode requires a non-empty qrContent string to encode.")
            }
            let symbology = arguments.keywords?.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "code128"
            action = .generateBarcode(content: barcodeText, symbology: symbology.isEmpty ? "code128" : symbology)
        case "createWiFiQRCard":
            let rawWiFi = (arguments.qrContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = rawWiFi
                .split(separator: "|", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let ssid = parts.first, !ssid.isEmpty else {
                return await context.markRecoverableToolFailure("createWiFiQRCard requires qrContent in 'SSID|password|WPA' format with a non-empty SSID.")
            }
            let password = parts.count >= 2 && !parts[1].isEmpty ? parts[1] : nil
            let security = parts.count >= 3 && !parts[2].isEmpty ? parts[2] : (password == nil ? "nopass" : "WPA")
            action = .createWiFiQRCodeCard(ssid: ssid, password: password, security: security)
        case "scanDocument":
            action = .scanDocumentPerspective(enhanceContrast: arguments.toggleOption ?? true)
        case "cleanDocumentScan":
            action = .enhanceCleanDocumentScan(monochrome: arguments.toggleOption ?? false)
        case "analyzeSaliencyHeatmap":
            action = .analyzeSaliencyHeatmap
        case "classifyImages":
            action = .classifyImages
        case "extractTextOCR":
            action = .extractTextOCR(timestampSeconds: arguments.timestampSeconds)
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

// 4. Image Composition Tool (`mediaCompose`)
nonisolated struct StudioImageComposeTool: Tool {
    let name = "composeImages"
    let description = "Compose multiple images into PDF, contact sheet, multi-page TIFF, sprite sheet, panorama, collage, side-by-side/stitched strip, animated GIF/WebP/APNG/HEICS, or slideshow MP4."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Composition operation.", .anyOf([
            "combineToPDF", "contactSheetPDF", "createMultiPageTIFF", "createSpriteSheet",
            "stitchPanorama", "createCollage", "sideBySideComparison", "stitchVertically",
            "stitchHorizontally", "createAnimatedGIF", "createAnimatedWebP", "createAnimatedAPNG",
            "createAnimatedHEICS", "createSlideshowVideo"
        ]))
        var operation: String

        @Guide(description: "For contactSheetPDF (2 or 3) or createSpriteSheet (0=auto or 1-16): grid columns.")
        var gridColumns: Int?

        @Guide(description: "For createCollage, sideBySideComparison, stitchVertically, or stitchHorizontally: output image format.", .anyOf(["jpeg", "png"]))
        var collageFormat: String?

        @Guide(description: "For createSlideshowVideo or animated GIF/WebP/APNG: seconds per photo/frame (0.04 to 15.0).")
        var secondsPerPhoto: Double?

        @Guide(description: "For combineToPDF: optional custom PDF document name.")
        var documentName: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "combineToPDF":
            action = .combineImagesToPDF(documentName: arguments.documentName)
        case "contactSheetPDF":
            action = .createImageContactSheetPDF(columns: max(2, min(arguments.gridColumns ?? 2, 3)))
        case "createMultiPageTIFF":
            action = .createMultiPageTIFF
        case "createSpriteSheet":
            action = .createSpriteSheetPNG(columns: max(0, min(arguments.gridColumns ?? 0, 16)))
        case "stitchPanorama":
            action = .stitchPanorama
        case "createCollage":
            let fmt: ThumbnailImageFormatChoice = arguments.collageFormat?.lowercased() == "png" ? .png : .jpeg
            action = .createImageCollage(format: fmt)
        case "sideBySideComparison":
            let fmt: ThumbnailImageFormatChoice = arguments.collageFormat?.lowercased() == "png" ? .png : .jpeg
            action = .createSideBySideComparison(format: fmt)
        case "stitchVertically":
            let fmt: ThumbnailImageFormatChoice = arguments.collageFormat?.lowercased() == "jpeg" ? .jpeg : .png
            action = .stitchImagesVertically(format: fmt)
        case "stitchHorizontally":
            let fmt: ThumbnailImageFormatChoice = arguments.collageFormat?.lowercased() == "jpeg" ? .jpeg : .png
            action = .stitchImagesHorizontally(format: fmt)
        case "createAnimatedGIF":
            let delay = max(0.08, min(arguments.secondsPerPhoto ?? 0.45, 3.0))
            action = .createAnimatedGIFFromImages(frameDelaySeconds: delay)
        case "createAnimatedWebP":
            let delay = max(0.04, min(arguments.secondsPerPhoto ?? 0.25, 5.0))
            action = .createAnimatedWebPOrAPNG(format: "webp", frameDelaySeconds: delay)
        case "createAnimatedAPNG":
            let delay = max(0.04, min(arguments.secondsPerPhoto ?? 0.25, 5.0))
            action = .createAnimatedWebPOrAPNG(format: "apng", frameDelaySeconds: delay)
        case "createAnimatedHEICS":
            let delay = max(0.04, min(arguments.secondsPerPhoto ?? 0.125, 2.0))
            action = .createAnimatedHEICS(fps: max(1.0, min(1.0 / delay, 30.0)), loopCount: 0)
        case "createSlideshowVideo":
            let secs = max(0.5, min(arguments.secondsPerPhoto ?? 2.5, 15.0))
            action = .createSlideshowVideo(secondsPerPhoto: secs)
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

// 5a. Video Timeline, Speed, Compression & Packaging Tool (`videoEdit`)
nonisolated struct StudioVideoTimelineTool: Tool {
    let name = "editVideoTimeline"
    let description = "AVFoundation/VideoToolbox/FFmpeg video timeline & delivery: trim, split/scene cut, silence cut, CFR frame rate, speed/timelapse/boomerang/reverse/loop, AV sync, fade, target-MB compress, remux, HLS, chapters, GIF, merge, or mute."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Video timeline operation.", .anyOf([
            "trim", "splitEqualClips", "splitByScenes", "losslessSegmentSplit", "removeSilence", "normalizeFrameRate",
            "changeSpeed", "speedRamp", "fixAVSyncOffset", "createTimelapse", "createPreviewLoop", "freezeFrame", "loopVideo",
            "reverseVideo", "createBoomerang", "fadeInOut", "compressToTargetMB", "remux",
            "packageHLSStream", "embedVideoChapters", "createGIF", "mergeClips", "crossfadeMerge", "mute"
        ]))
        var operation: String

        @Guide(description: "For trim: start seconds. For freezeFrame: timestamp seconds to freeze.")
        var startSeconds: Double?

        @Guide(description: "For trim: end seconds. For freezeFrame: hold duration seconds (1-6, default 2.5). For createPreviewLoop: clip duration seconds (0.5-3.0, default 1.2).")
        var endSeconds: Double?

        @Guide(description: "For splitEqualClips: clip count (2-6). For createPreviewLoop: clip count (3-8, default 5). For packageHLSStream: max renditions (1-3, default 3).")
        var segmentCount: Int?

        @Guide(description: "For losslessSegmentSplit: segment duration in seconds (e.g. 30, 60).")
        var segmentSeconds: Int?

        @Guide(description: "For changeSpeed (0.25-4.0) or createTimelapse (4.0-60.0): speed multiplier.")
        var speedMultiplier: Double?

        @Guide(description: "For loopVideo: repeat count (2 to 10, default 3).")
        var loopCount: Int?

        @Guide(description: "For fadeInOut: fade-in seconds (default 1.0). For crossfadeMerge: transition duration seconds (0.25-3.0, default 0.8).")
        var fadeInSeconds: Double?

        @Guide(description: "For fadeInOut: fade-out duration in seconds (default 1.5).")
        var fadeOutSeconds: Double?

        @Guide(description: "For compressToTargetMB: target size in MB (e.g. 10, 25).")
        var targetSizeMB: Double?

        @Guide(description: "For remux: mp4/mov/mkv. For crossfadeMerge: fade/dissolve/wipeleft/slideleft/smoothleft/circleopen/zoomin. For embedVideoChapters: optional ';' list like '0:00 Intro; 1:30 Demo'.")
        var containerFormat: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "losslessSegmentSplit":
            action = .losslessSegmentSplit(segmentSeconds: max(2, min(arguments.segmentSeconds ?? 30, 3600)))
        case "compressToTargetMB":
            action = .compressVideoToTargetSize(targetMB: max(1.0, min(arguments.targetSizeMB ?? 10.0, 4096.0)))
        case "trim":
            guard arguments.startSeconds != nil || arguments.endSeconds != nil else {
                return await context.markRecoverableToolFailure("trim requires at least startSeconds or endSeconds so the exact clip range is not guessed. Specify startSeconds/endSeconds or ask the user for the desired timestamps.")
            }
            let start = max(0, arguments.startSeconds ?? 0)
            if let explicitEnd = arguments.endSeconds, explicitEnd <= start {
                return await context.markRecoverableToolFailure("trim received an invalid range where endSeconds (\(explicitEnd)) is less than or equal to startSeconds (\(start)). Provide a valid range with endSeconds > startSeconds.")
            }
            let end = max(start + 0.5, arguments.endSeconds ?? (start + 10.0))
            action = .trimVideo(startSeconds: start, endSeconds: end)
        case "normalizeFrameRate":
            let fps = arguments.speedMultiplier ?? Double(arguments.segmentSeconds ?? 30)
            action = .normalizeVideoFrameRate(targetFPS: max(12.0, min(fps, 120.0)))
        case "splitEqualClips":
            action = .splitVideoIntoEqualClips(segmentCount: max(2, min(arguments.segmentCount ?? 2, 6)))
        case "splitByScenes":
            let rawSens = arguments.fadeInSeconds ?? 0.65
            let normSens = rawSens > 1.0 ? (rawSens / 100.0) : rawSens
            action = .splitVideoByScenes(sensitivity: Float(max(0.2, min(normSens, 0.95))))
        case "changeSpeed":
            let speed = StudioAgentParsing.nearestVideoSpeed(arguments.speedMultiplier ?? 2.0)
            action = .changeVideoSpeed(speed: speed)
        case "createTimelapse":
            action = .createTimelapseVideo(speedMultiplier: max(4.0, min(arguments.speedMultiplier ?? 10.0, 60.0)), blendFrames: true)
        case "createPreviewLoop":
            action = .createVideoPreviewLoop(
                clipCount: max(3, min(arguments.segmentCount ?? 5, 8)),
                clipDurationSeconds: max(0.5, min(arguments.endSeconds ?? 1.2, 3.0))
            )
        case "freezeFrame":
            guard let atSec = arguments.startSeconds, atSec >= 0 else {
                return await context.markRecoverableToolFailure("freezeFrame requires a timestamp in startSeconds (in seconds) specifying where to freeze. Provide startSeconds or ask the user.")
            }
            action = .freezeFrameHighlight(
                atSeconds: max(0.05, atSec),
                holdSeconds: max(1.0, min(arguments.endSeconds ?? 2.5, 6.0)),
                emphasize: true
            )
        case "loopVideo":
            action = .loopVideo(repeatCount: max(2, min(arguments.loopCount ?? 3, 10)))
        case "removeSilence":
            action = .removeVideoSilence
        case "reverseVideo":
            action = .reverseVideo
        case "createBoomerang":
            action = .createBoomerangVideo
        case "fadeInOut":
            action = .addVideoFadeInOut(
                fadeInSeconds: max(0, arguments.fadeInSeconds ?? 1.0),
                fadeOutSeconds: max(0, arguments.fadeOutSeconds ?? 1.5)
            )
        case "mute":
            action = .muteVideo
        case "remux":
            let container: RemuxContainerChoice = switch arguments.containerFormat?.lowercased() {
            case "mov": .mov
            case "mkv": .mkv
            default: .mp4
            }
            action = .remuxVideo(container: container)
        case "packageHLSStream":
            action = .packageHLSStream(maxRenditions: max(1, min(arguments.segmentCount ?? 3, 3)))
        case "embedVideoChapters":
            action = .embedVideoChapters(chaptersSpec: arguments.containerFormat)
        case "createGIF":
            action = .createGIF(resolution: .hd720p, fps: .fps15, speed: .x1_5)
        case "mergeClips":
            action = .mergeVideoClips
        case "speedRamp":
            guard arguments.startSeconds != nil || arguments.endSeconds != nil else {
                return await context.markRecoverableToolFailure("speedRamp requires startSeconds and/or endSeconds defining the ramp segment. Provide the time window or ask the user.")
            }
            let s = max(0.0, arguments.startSeconds ?? 0.0)
            let e = max(s + 0.5, arguments.endSeconds ?? (s + 4.0))
            action = .speedRampVideo(
                startSeconds: s,
                endSeconds: e,
                speedMultiplier: max(0.25, min(arguments.speedMultiplier ?? 0.5, 4.0))
            )
        case "fixAVSyncOffset":
            guard let rawOffset = arguments.startSeconds ?? arguments.fadeInSeconds, rawOffset != 0 else {
                return await context.markRecoverableToolFailure("fixAVSyncOffset requires a non-zero offset in startSeconds (milliseconds like 150/-200 or seconds like 0.25). Provide the desired audio sync offset or ask the user.")
            }
            let ms = abs(rawOffset) <= 2.5 ? (rawOffset * 1000.0) : rawOffset
            action = .fixAVSyncOffset(offsetMilliseconds: max(-2000.0, min(ms, 2000.0)))
        case "crossfadeMerge":
            action = .crossfadeMergeVideos(
                transition: arguments.containerFormat ?? "fade",
                durationSeconds: max(0.25, min(arguments.fadeInSeconds ?? 0.8, 3.0))
            )
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

// 5b. Video Framing, GPU Overlays & Audio Mixing Tool (`videoEdit`)
nonisolated struct StudioVideoFrameAndMixTool: Tool {
    let name = "styleAndMixVideo"
    let description = "CoreImage/AVFoundation video framing, overlays & mixing: crop/margin-trim/reframe/rotate, filters/grain/halation, text/timecode/subtitle/logo/HUD overlays, split/grid/PiP, audio mux/BGM ducking, Ken Burns, or parallax."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Video framing, styling, or mixing operation.", .anyOf([
            "autoCropBlackBars", "cropMargins", "applyFilter", "applyFilmGrainVignette", "halationGlow", "addTextOverlay", "addProgressBar", "addLetterboxBars",
            "addSafeZoneGuide", "addAudioSpectrumOverlay", "burnLowerThird",
            "burnTimecode", "burnSubtitles", "overlayLogo", "rotate", "flipHorizontal", "reframeAspectRatio",
            "cropAspectRatio", "splitScreenCompare", "videoGridWall", "pictureInPicture",
            "muxWithAudio", "mixBackgroundMusic", "autoDuckBGM", "kenBurnsVideo", "depthParallaxVideo"
        ]))
        var operation: String

        @Guide(description: "For applyFilter: mono/vivid/warm/sepia/autoEnhance/blur/sharpen. For applyFilmGrainVignette: cinema35mm/16mm/noir/warm.")
        var filterStyle: String?

        @Guide(description: "For depthParallaxVideo: dolly/orbit/wipe. For kenBurnsVideo: auto/zoomIn/zoomOut/panLeft/panRight. For burnLowerThird: optional subtitle/role line.")
        var motionStyle: String?

        @Guide(description: "For addTextOverlay: caption/title text. For cropMargins: 'top,bottom,left,right' margin percentages (e.g. '10,10,0,0'). For burnLowerThird: speaker name/headline (use 'Name | Subtitle' or motionStyle for subtitle). For burnTimecode: optional reel/slate label prefix.")
        var overlayText: String?

        @Guide(description: "For addTextOverlay: vertical placement.", .anyOf(["top", "center", "bottom"]))
        var overlayPosition: String?

        @Guide(description: "For pictureInPicture, overlayLogo, or burnTimecode: corner placement.", .anyOf([
            "bottomRight", "bottomLeft", "topRight", "topLeft"
        ]))
        var cornerPlacement: String?

        @Guide(description: "For rotate: clockwise degrees (90, 180, or 270). For burnLowerThird: start second (default 1).")
        var rotationDegrees: Int?

        @Guide(description: "For reframeAspectRatio or cropAspectRatio: target aspect ratio.", .anyOf(["9:16", "1:1", "4:5", "16:9"]))
        var aspectRatio: String?

        @Guide(description: "For reframeAspectRatio: background fill style.", .anyOf(["blur", "black", "white"]))
        var backgroundStyle: String?

        @Guide(description: "For mixBackgroundMusic: volume (0.05-1.0). For autoDuckBGM: duck dB (-24..-3). For applyFilmGrainVignette: intensity (0.15-1.0). For burnLowerThird: duration seconds (1-30, default 5). For kenBurnsVideo: seconds per photo (1.5-12).")
        var musicVolume: Double?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "autoCropBlackBars":
            action = .autoCropBlackBars
        case "cropMargins":
            let nums = (arguments.overlayText ?? "")
                .split(whereSeparator: { $0 == "," || $0 == "|" || $0 == " " })
                .compactMap { Double($0.replacingOccurrences(of: "%", with: "")) }
            let top = nums.count >= 1 ? nums[0] : (arguments.musicVolume ?? 0.0)
            let bottom = nums.count >= 2 ? nums[1] : (nums.count == 1 ? nums[0] : 0.0)
            let left = nums.count >= 3 ? nums[2] : 0.0
            let right = nums.count >= 4 ? nums[3] : (nums.count == 3 ? nums[2] : 0.0)
            guard (top > 0 || bottom > 0 || left > 0 || right > 0), (top + bottom) < 80.0, (left + right) < 80.0 else {
                return await context.markRecoverableToolFailure("cropMargins requires at least one positive margin percentage in overlayText formatted as 'top,bottom,left,right' (e.g. '10,10,0,0') with total vertical and horizontal crop each under 80%.")
            }
            action = .cropVideoMargins(topPercent: top, bottomPercent: bottom, leftPercent: left, rightPercent: right)
        case "applyFilter":
            let style = StudioImageFilterStyle(rawValue: arguments.filterStyle ?? "") ?? .autoEnhance
            action = .applyVideoFilter(style: style)
        case "applyFilmGrainVignette":
            let raw = arguments.musicVolume ?? 0.65
            let norm = raw > 1.0 ? (raw / 100.0) : raw
            action = .applyVideoVignetteAndGrain(
                style: arguments.filterStyle ?? "cinema35mm",
                intensity: max(0.15, min(norm, 1.0))
            )
        case "halationGlow":
            let raw = arguments.musicVolume ?? 0.65
            let norm = raw > 1.0 ? (raw / 100.0) : raw
            action = .applyVideoHalationGlow(
                style: arguments.filterStyle ?? "cinema35mm",
                intensity: max(0.15, min(norm, 1.0))
            )
        case "addTextOverlay":
            guard let text = arguments.overlayText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return await context.markRecoverableToolFailure("addTextOverlay requires non-empty text in overlayText. Provide the requested overlay text or ask the user.")
            }
            action = .addVideoTextOverlay(
                text: text,
                position: arguments.overlayPosition ?? "bottom"
            )
        case "burnLowerThird":
            guard let rawText = arguments.overlayText?.trimmingCharacters(in: .whitespacesAndNewlines), !rawText.isEmpty else {
                return await context.markRecoverableToolFailure("burnLowerThird requires a non-empty speaker name or headline in overlayText (e.g. 'Jane Doe | Product Lead'). Provide the title text or ask the user.")
            }
            let parts = rawText.split(separator: "|", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            let name = parts.first.flatMap { $0.isEmpty ? nil : $0 } ?? rawText
            let subtitle = (parts.count > 1 ? parts[1] : nil) ?? arguments.motionStyle
            action = .burnLowerThirdTitle(
                name: name,
                subtitle: subtitle,
                startSeconds: Double(max(0, arguments.rotationDegrees ?? 1)),
                durationSeconds: max(1.0, min(arguments.musicVolume ?? 5.0, 30.0))
            )
        case "burnTimecode":
            action = .burnTimecodeOnVideo(
                label: arguments.overlayText,
                corner: arguments.cornerPlacement ?? "bottomRight"
            )
        case "burnSubtitles":
            action = .burnSubtitlesOnVideo
        case "overlayLogo":
            action = .overlayLogoOnVideo(corner: arguments.cornerPlacement ?? "bottomRight")
        case "rotate":
            action = .rotateVideo(degrees: arguments.rotationDegrees ?? 90)
        case "flipHorizontal":
            action = .flipVideoHorizontally
        case "reframeAspectRatio":
            action = .reframeVideo(
                aspectRatio: arguments.aspectRatio ?? "9:16",
                backgroundStyle: arguments.backgroundStyle ?? "blur"
            )
        case "cropAspectRatio":
            action = .cropVideoToAspectRatio(aspectRatio: arguments.aspectRatio ?? "9:16")
        case "splitScreenCompare":
            action = .createSplitScreenVideo
        case "videoGridWall":
            action = .createVideoGridWall
        case "pictureInPicture":
            action = .createPictureInPictureVideo(corner: arguments.cornerPlacement ?? "bottomRight")
        case "muxWithAudio":
            action = .muxVideoAndAudio
        case "mixBackgroundMusic":
            action = .mixBackgroundMusic(musicVolume: Float(arguments.musicVolume ?? 0.22))
        case "autoDuckBGM":
            let depth = arguments.musicVolume.map { $0 < 0 ? $0 : -12.0 } ?? -12.0
            action = .autoDuckBackgroundMusic(duckDepthDB: max(-24.0, min(depth, -3.0)))
        case "kenBurnsVideo":
            action = .createKenBurnsVideo(
                motionStyle: arguments.motionStyle ?? "auto",
                secondsPerPhoto: max(1.5, min(arguments.musicVolume ?? 4.0, 12.0))
            )
        case "addProgressBar":
            action = .addVideoProgressBar(
                position: arguments.overlayPosition ?? "bottom",
                colorHex: arguments.overlayText?.hasPrefix("#") == true ? (arguments.overlayText ?? "#FF3B30") : "#FF3B30",
                heightPixels: max(2, min(arguments.rotationDegrees ?? 10, 48))
            )
        case "addLetterboxBars":
            action = .addLetterboxBars(
                aspectRatio: arguments.aspectRatio ?? arguments.filterStyle ?? "2.39:1",
                colorHex: arguments.overlayText?.hasPrefix("#") == true ? (arguments.overlayText ?? "#000000") : "#000000"
            )
        case "addSafeZoneGuide":
            action = .addSafeZoneGuide(platform: arguments.filterStyle ?? arguments.motionStyle ?? "reels")
        case "addAudioSpectrumOverlay":
            action = .addVideoAudioSpectrumOverlay(
                position: arguments.overlayPosition ?? "bottom",
                colorHex: arguments.overlayText?.hasPrefix("#") == true ? (arguments.overlayText ?? "#38BDF8") : "#38BDF8"
            )
        case "depthParallaxVideo":
            action = .createDepthParallaxVideo(motionStyle: arguments.motionStyle ?? "dolly")
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

// 6. Video Visuals Tool (`videoVisual`)
nonisolated struct StudioVideoVisualTool: Tool {
    let name = "extractVideoVisuals"
    let description = "Video visuals & Vision analysis: scene keyframes, storyboards, smart/title thumbnails, highlight clips, or frame capture."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Visual extraction operation.", .anyOf([
            "detectScenes", "interactiveStoryboard", "smartThumbnailPack", "pickBestThumbnail",
            "extractHighlightClip", "createTitleThumbnail", "captureFrameAtTimestamp",
            "extractMultipleFrames", "createStoryboard"
        ]))
        var operation: String

        @Guide(description: "For extractHighlightClip: target highlight clip duration in seconds (3 to 30, default 10).")
        var clipDurationSeconds: Double?

        @Guide(description: "For createTitleThumbnail: bold headline text to overlay on the video cover.")
        var coverTitle: String?

        @Guide(description: "For createTitleThumbnail: optional smaller subtitle below the headline.")
        var coverSubtitle: String?

        @Guide(description: "For captureFrameAtTimestamp: target timestamp in seconds.")
        var timestampSeconds: Double?

        @Guide(description: "For extractMultipleFrames, createStoryboard, or smartThumbnailPack: frame count (2 to 12).")
        var frameCount: Int?

        @Guide(description: "Output image format.", .anyOf(["png", "jpeg"]))
        var format: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let fmt: ThumbnailImageFormatChoice = arguments.format?.lowercased() == "jpeg" ? .jpeg : .png
        let action: StudioResolvedAction
        switch arguments.operation {
        case "detectScenes":
            action = .detectVideoScenes(sensitivity: 0.65, exportKeyframes: true)
        case "interactiveStoryboard":
            action = .generateInteractiveVideoStoryboardHTML
        case "smartThumbnailPack":
            action = .generateSmartVideoThumbnailPack(count: max(1, min(arguments.frameCount ?? 3, 4)))
        case "extractHighlightClip":
            action = .extractVideoHighlightClip(clipDurationSeconds: arguments.clipDurationSeconds ?? 10.0)
        case "createTitleThumbnail":
            guard let title = arguments.coverTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
                return await context.markRecoverableToolFailure("createTitleThumbnail requires a non-empty coverTitle. Pass the thumbnail headline or ask the user what title to render.")
            }
            action = .createTitleThumbnail(title: title, subtitle: arguments.coverSubtitle)
        case "captureFrameAtTimestamp":
            guard let ts = arguments.timestampSeconds, ts >= 0 else {
                return await context.markRecoverableToolFailure("captureFrameAtTimestamp requires a non-negative timestampSeconds value (in seconds). Provide the timestamp or ask the user.")
            }
            action = .captureVideoFrameAt(timestampSeconds: ts, format: fmt)
        case "extractMultipleFrames":
            action = .extractMultipleFrames(count: max(2, min(arguments.frameCount ?? 4, 12)), format: fmt)
        case "createStoryboard":
            action = .createVideoStoryboard(frameCount: max(4, min(arguments.frameCount ?? 6, 12)), format: fmt)
        case "pickBestThumbnail":
            action = .pickBestThumbnail(format: fmt)
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

// 6b. Apple Silicon VideoToolbox (VTFrameProcessor), Vision & CoreImage Video Restoration & Intelligence Tool (`videoEnhance`)
nonisolated struct StudioVideoEnhanceTool: Tool {
    let name = "enhanceVideo"
    let description = "VideoToolbox/Vision/CoreImage video lab: 2x/4x upscale, FPS interp, denoise/stabilize, Log-709, split/clarity/tilt-shift/curve/chromatic/pop/flare/thermal/CRT/cross-proc/Pro-Mist/dodge-burn, WB/shadows/dehaze/LUT/HDR, lens, proxy, face/text/bg, chroma, spatial."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Video restoration, Log/color/lens/curve/chromatic/selective-pop/flare/thermal/CRT/cross-process/Pro-Mist/dodge-burn grading, HDR tone-mapping, NLE proxy, privacy, matting, chroma-key, LUT grading, Spatial MV-HEVC, or subject-tracking operation.", .anyOf([
            "superResolution", "frameInterpolation", "temporalDenoise", "deflicker", "deinterlace",
            "motionBlur", "stabilize", "autoEnhance", "autoWhiteBalance", "recoverShadowsHighlights", "dehaze",
            "logToRec709", "splitToning", "sharpenClarity", "tiltShift", "chromaticAberration", "toneCurve", "selectiveColorPop", "anamorphicFlare", "falseColorThermal", "crtScanlines", "crossProcess", "blackProMist", "radialDodgeBurn", "colorCorrect", "correctLensDistortion",
            "toneMapHDRToSDR", "generateEditProxy",
            "blurFaces", "redactText", "blurBackground", "replaceBackground",
            "removeBackgroundAlpha", "chromaKey", "smartTrackReframe", "colorGradeLUT", "convertSpatialVideo"
        ]))
        var operation: String

        @Guide(description: "For superResolution: scale (2 or 4). For frameInterpolation: multiplier (2 or 4). For deflicker: smoothing window (3-25, default 7).")
        var scaleOrMultiplier: Int?

        @Guide(description: "For frameInterpolation: slow-mo. For deflicker: deband. For blurFaces/redactText: mosaic. For chromaKey: true for transparent HEVC alpha .mov. For autoEnhance: clarity.")
        var toggleOption: Bool?

        @Guide(description: "For temporalDenoise (0.1–1.0), stabilize (0.2–1.0), chromaKey tolerance (0.08–0.55), colorGradeLUT intensity (0.1–1.0), motionBlur (1–100), or blurBackground radius (4–48).")
        var strength: Double?

        @Guide(description: "For generateEditProxy: proresProxy/proresLT/h264_720p. For smartTrackReframe: 9:16/1:1/4:5/16:9. For replaceBackground: hex. For chromaKey: green/blue/#RRGGBB. For removeBackgroundAlpha: hevc/prores. For redactText: keywords. For colorGradeLUT: preset. For convertSpatialVideo: sbs/topBottom/left2d/right2d/anaglyph.")
        var aspectOrBackdrop: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "superResolution":
            let scale = Double(arguments.scaleOrMultiplier ?? 2)
            action = .upscaleVideoSuperResolution(scaleFactor: scale >= 3.0 ? 4.0 : 2.0)
        case "frameInterpolation":
            let mult = (arguments.scaleOrMultiplier ?? 2) >= 4 ? 4 : 2
            action = .interpolateVideoFrameRate(multiplier: mult, slowMotion: arguments.toggleOption ?? false)
        case "temporalDenoise":
            let raw = arguments.strength ?? 0.55
            let normalized = raw > 1.0 ? (raw / 100.0) : raw
            action = .denoiseVideoTemporally(strength: max(0.1, min(normalized, 1.0)))
        case "deflicker":
            action = .deflickerVideo(windowSize: max(3, min(arguments.scaleOrMultiplier ?? 7, 25)), deband: arguments.toggleOption ?? true)
        case "deinterlace":
            action = .deinterlaceVideo
        case "motionBlur":
            let raw = arguments.strength ?? 50.0
            let scaled = raw <= 1.0 ? Int((raw * 100.0).rounded()) : Int(raw.rounded())
            action = .applyVideoMotionBlur(strength: max(1, min(scaled, 100)))
        case "stabilize":
            let raw = arguments.strength ?? 0.65
            let normalized = raw > 1.0 ? (raw / 100.0) : raw
            action = .stabilizeVideoWithVision(smoothness: max(0.2, min(normalized, 1.0)))
        case "autoEnhance":
            action = .autoEnhanceVideo(sharpen: arguments.toggleOption ?? true)
        case "autoWhiteBalance":
            let raw = arguments.strength ?? 0.85
            let norm = raw > 1.0 ? (raw / 100.0) : raw
            action = .autoWhiteBalanceVideo(strength: max(0.1, min(norm, 1.0)))
        case "recoverShadowsHighlights":
            let raw = arguments.strength ?? 0.45
            let norm = raw > 1.0 ? (raw / 100.0) : raw
            let clamped = max(0.0, min(norm, 1.0))
            action = .recoverVideoShadowsHighlights(shadowBoost: clamped, highlightRecovery: clamped)
        case "dehaze":
            let raw = arguments.strength ?? 0.65
            let norm = raw > 1.0 ? (raw / 100.0) : raw
            action = .dehazeVideo(strength: max(0.15, min(norm, 1.0)))
        case "logToRec709":
            let profile = arguments.aspectOrBackdrop ?? "appleLog"
            let ev = max(-2.5, min(arguments.strength ?? 0.0, 2.5))
            action = .convertVideoLogToRec709(profile: profile, exposureEV: ev, saturation: 1.08)
        case "splitToning":
            let pair = (arguments.aspectOrBackdrop ?? "#FFD28A,#1D4E89")
                .split(whereSeparator: { $0 == "," || $0 == "|" || $0 == "/" })
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            let hi = pair.first.flatMap { $0.isEmpty ? nil : $0 } ?? "#FFD28A"
            let sh = pair.count > 1 && !pair[1].isEmpty ? pair[1] : "#1D4E89"
            action = .applyVideoSplitToning(highlightHex: hi, shadowHex: sh, balance: max(-1.0, min(arguments.strength ?? 0.0, 1.0)))
        case "sharpenClarity":
            action = .sharpenVideoClarity(
                amount: max(0.1, min(arguments.strength ?? 0.55, 2.0)),
                radius: max(0.4, min(Double(arguments.scaleOrMultiplier ?? 2), 8.0))
            )
        case "tiltShift":
            let focusY: Double = {
                switch arguments.aspectOrBackdrop?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "top", "upper": return 0.72
                case "bottom", "lower": return 0.28
                default: return 0.50
                }
            }()
            action = .applyVideoTiltShift(
                focusY: focusY,
                bandHeight: 0.28,
                blurRadius: max(4.0, min(arguments.strength ?? 14.0, 40.0))
            )
        case "chromaticAberration":
            let shiftPx = max(1.0, min(arguments.strength ?? 5.0, 24.0))
            let falloff = arguments.toggleOption == false ? 0.0 : 0.75
            action = .applyVideoChromaticAberration(shiftPx: shiftPx, radialFalloff: falloff)
        case "toneCurve":
            let rawStr = arguments.strength ?? 0.85
            let normStr = rawStr > 1.0 ? (rawStr / 100.0) : rawStr
            action = .applyVideoToneCurve(
                preset: arguments.aspectOrBackdrop ?? "cinema",
                strength: max(0.15, min(normStr, 1.0))
            )
        case "selectiveColorPop":
            let parsedHue: Double? = {
                guard let raw = arguments.aspectOrBackdrop?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
                    return nil
                }
                switch raw {
                case "red": return 0.0
                case "orange": return 30.0
                case "yellow": return 58.0
                case "green": return 120.0
                case "cyan", "teal": return 185.0
                case "blue": return 225.0
                case "purple", "violet": return 280.0
                case "magenta", "pink": return 325.0
                default: return Double(raw)
                }
            }()
            guard let hueDeg = parsedHue else {
                return await context.markRecoverableToolFailure("selectiveColorPop requires aspectOrBackdrop specifying the target hue name (red/orange/yellow/green/cyan/blue/purple/magenta) or hue angle in degrees (0-360). Specify the color to isolate or ask the user.")
            }
            let tol = max(12.0, min(arguments.strength ?? 28.0, 90.0))
            action = .applyVideoSelectiveColorPop(targetHueDegrees: hueDeg, toleranceDegrees: tol)
        case "anamorphicFlare":
            let rawInt = arguments.strength ?? 0.72
            let normInt = rawInt > 2.0 ? (rawInt / 100.0) : rawInt
            let tint = (arguments.aspectOrBackdrop?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "#3BA4FF"
            action = .applyVideoAnamorphicFlare(intensity: max(0.15, min(normInt, 1.5)), tintHex: tint)
        case "falseColorThermal":
            let rawInt = arguments.strength ?? 1.0
            let normInt = rawInt > 1.0 ? (rawInt / 100.0) : rawInt
            action = .applyVideoThermalFalseColor(mode: arguments.aspectOrBackdrop ?? "ireExposure", intensity: max(0.15, min(normInt, 1.0)))
        case "crtScanlines":
            let rawInt = arguments.strength ?? 0.65
            let normInt = rawInt > 1.0 ? (rawInt / 100.0) : rawInt
            action = .applyVideoGlitchScanlines(style: arguments.aspectOrBackdrop ?? "crt", intensity: max(0.15, min(normInt, 1.0)))
        case "crossProcess":
            let rawInt = arguments.strength ?? 0.80
            let normInt = rawInt > 1.0 ? (rawInt / 100.0) : rawInt
            action = .applyVideoCrossProcess(style: arguments.aspectOrBackdrop ?? "e6ToC41", intensity: max(0.15, min(normInt, 1.0)))
        case "blackProMist":
            let rawStr = arguments.strength ?? 0.50
            let normStr = rawStr > 1.0 ? (rawStr / 100.0) : rawStr
            let warmth = arguments.aspectOrBackdrop.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0.25
            action = .applyVideoDiffusionGlow(strength: max(0.10, min(normStr, 1.0)), warmth: max(-0.5, min(warmth, 1.0)))
        case "radialDodgeBurn":
            let parts = (arguments.aspectOrBackdrop ?? "0.45,-0.75")
                .split(whereSeparator: { $0 == "," || $0 == "|" || $0 == "/" })
                .compactMap { Double(String($0).trimmingCharacters(in: .whitespacesAndNewlines)) }
            let cEV = parts.first ?? 0.45
            let eEV = parts.count > 1 ? parts[1] : -0.75
            let rawRad = arguments.strength ?? 0.55
            let normRad = rawRad > 1.0 ? (rawRad / 100.0) : rawRad
            action = .applyVideoRadialDodgeBurn(centerEV: max(-2.0, min(cEV, 2.0)), edgeEV: max(-3.0, min(eEV, 1.5)), radius: max(0.20, min(normRad, 0.95)))
        case "generateEditProxy":
            action = .generateEditProxyVideo(profile: arguments.aspectOrBackdrop ?? "proresProxy")
        case "blurFaces":
            action = .blurFacesInVideo(mosaic: arguments.toggleOption ?? true)
        case "redactText":
            let terms = (arguments.aspectOrBackdrop ?? "")
                .split(separator: ",")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            action = .redactTextInVideo(keywords: terms, mosaic: arguments.toggleOption ?? true)
        case "blurBackground":
            action = .blurVideoBackground(blurRadius: max(4.0, min(arguments.strength ?? 18.0, 48.0)))
        case "replaceBackground":
            action = .replaceVideoBackground(hexColor: arguments.aspectOrBackdrop ?? "#00FF00")
        case "removeBackgroundAlpha":
            action = .removeVideoBackgroundWithAlpha(codec: arguments.aspectOrBackdrop ?? "hevc")
        case "chromaKey":
            let rawTol = arguments.strength ?? 0.25
            let tol = rawTol > 1.0 ? (rawTol / 100.0) : rawTol
            action = .chromaKeyVideo(
                keyColor: arguments.aspectOrBackdrop ?? "green",
                tolerance: max(0.08, min(tol, 0.55)),
                transparentAlpha: arguments.toggleOption ?? false
            )
        case "smartTrackReframe":
            let raw = arguments.aspectOrBackdrop?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "9:16"
            let valid: Set<String> = ["9:16", "1:1", "4:5", "16:9"]
            action = .smartSubjectReframeVideo(aspectRatio: valid.contains(raw) ? raw : "9:16")
        case "colorGradeLUT":
            let raw = arguments.strength ?? 1.0
            let normalized = raw > 1.0 ? (raw / 100.0) : raw
            action = .applyColorLUTToVideo(
                preset: arguments.aspectOrBackdrop ?? "tealOrange",
                intensity: max(0.1, min(normalized, 1.0))
            )
        case "colorCorrect":
            let spec = (arguments.aspectOrBackdrop ?? "").lowercased()
            let ev = max(-2.5, min(arguments.strength ?? 0.25, 2.5))
            let tempShift: Double = spec.contains("warm") ? 900.0 : (spec.contains("cool") ? -900.0 : 0.0)
            let contrast: Double = spec.contains("punch") || spec.contains("high") ? 1.15 : 1.05
            let sat: Double = spec.contains("vivid") ? 1.22 : (spec.contains("muted") ? 0.85 : 1.08)
            action = .colorCorrectVideo(exposureEV: ev, temperatureShift: tempShift, contrast: contrast, saturation: sat)
        case "correctLensDistortion":
            let raw = arguments.strength ?? -0.22
            let k = abs(raw) > 1.0 ? -(raw / 100.0) : raw
            action = .correctVideoLensDistortion(strength: max(-0.65, min(k, 0.65)))
        case "toneMapHDRToSDR":
            action = .toneMapHDRVideo(
                targetPeakNits: max(80.0, min(arguments.strength ?? 100.0, 400.0)),
                saturationBoost: 1.04
            )
        case "convertSpatialVideo":
            action = .convertSpatialVideo(mode: arguments.aspectOrBackdrop ?? "sbs")
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

// 7. Audio Editing Tool (`audioEdit`)
nonisolated struct StudioAudioEditTool: Tool {
    let name = "editAudio"
    let description = "AVFoundation/SoundAnalysis/FFmpeg audio: extract, ringtone, trim/split, shaped fades, speed/reverse/seamless loop, normalize, denoise, silence trim, merge/duck BGM, voice enhance, spectrum/sound AI, waveform PNG/video, or podcast preset."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Core audio operation.", .anyOf([
            "extractAudio", "createRingtoneM4R", "trimAudio", "shapeFadeCurve", "changeAudioSpeed", "reverseAudio", "loopAudio", "createSeamlessLoop",
            "splitEqualClips", "splitBySilence", "normalizeLoudness", "trimSilence", "denoiseAudio", "mergeAudio",
            "crossfadeMergeAudio", "autoDuckBGM", "adjustVolumeOrFade", "enhanceVoice",
            "analyzeAudioSpectrum", "classifyAudioSounds", "extractSoundHighlight",
            "renderWaveformPNG", "createWaveformVideo", "podcastPreset"
        ]))
        var operation: String

        @Guide(description: "For extractAudio: target audio format.", .anyOf(["mp3", "m4a", "flac", "wav", "opus"]))
        var audioFormat: String?

        @Guide(description: "For trimAudio or createRingtoneM4R: start time in seconds.")
        var startSeconds: Double?

        @Guide(description: "For trimAudio or createRingtoneM4R: end time in seconds (ringtones cap at 30s).")
        var endSeconds: Double?

        @Guide(description: "For changeAudioSpeed: playback speed multiplier (0.5 to 2.0).")
        var speedMultiplier: Double?

        @Guide(description: "For loopAudio (2-10 repeats) or splitEqualClips (2-6 parts).")
        var repeatOrSegmentCount: Int?

        @Guide(description: "For crossfadeMergeAudio: crossfade overlap in seconds (0.5 to 8.0, default 2.5).")
        var crossfadeSeconds: Double?

        @Guide(description: "For adjustVolumeOrFade: volume multiplier (0.2 to 2.0, default 1.0).")
        var volumeMultiplier: Double?

        @Guide(description: "For adjustVolumeOrFade: fade-in seconds (default 0).")
        var fadeInSeconds: Double?

        @Guide(description: "For adjustVolumeOrFade: fade-out seconds (default 0).")
        var fadeOutSeconds: Double?

        @Guide(description: "For renderWaveformPNG / createWaveformVideo: title. For extractSoundHighlight: target sound hint.")
        var titleOrSoundHint: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "createRingtoneM4R":
            let start = max(0, arguments.startSeconds ?? 0)
            let dur = arguments.endSeconds.map { max(1.0, min($0 - start, 30.0)) } ?? 30.0
            action = .createRingtoneM4R(startSeconds: start, durationSeconds: dur)
        case "changeAudioSpeed":
            action = .changeAudioSpeed(speedMultiplier: arguments.speedMultiplier ?? 1.5)
        case "reverseAudio":
            action = .reverseAudio
        case "analyzeAudioSpectrum":
            action = .analyzeAudioSpectrum
        case "enhanceVoice":
            action = .enhanceVoiceClarity
        case "normalizeLoudness":
            action = .normalizeAudioLoudness
        case "trimSilence":
            action = .trimAudioSilence
        case "denoiseAudio":
            let raw = arguments.volumeMultiplier ?? 0.6
            let strength = raw > 1.0 ? min(1.0, raw / 100.0) : max(0.15, min(raw, 1.0))
            action = .denoiseAudio(strength: strength)
        case "mergeAudio":
            action = .mergeAudioClips
        case "loopAudio":
            action = .loopAudio(repeatCount: max(2, min(arguments.repeatOrSegmentCount ?? 3, 10)))
        case "splitEqualClips":
            action = .splitAudioIntoEqualClips(segmentCount: max(2, min(arguments.repeatOrSegmentCount ?? 2, 6)))
        case "splitBySilence":
            let minSil = max(0.25, min(arguments.crossfadeSeconds ?? 0.8, 5.0))
            let thresh = arguments.volumeMultiplier.map { $0 < 0 ? max(-60.0, min($0, -15.0)) : -35.0 } ?? -35.0
            action = .splitAudioBySilence(minSilenceSeconds: minSil, noiseThresholdDB: thresh)
        case "crossfadeMergeAudio":
            action = .crossfadeAudioClips(crossfadeSeconds: arguments.crossfadeSeconds ?? 2.5)
        case "autoDuckBGM":
            let depth = arguments.volumeMultiplier.map { $0 < 0 ? $0 : -12.0 } ?? -12.0
            action = .autoDuckBackgroundMusic(duckDepthDB: max(-24.0, min(depth, -3.0)))
        case "trimAudio":
            guard arguments.startSeconds != nil || arguments.endSeconds != nil else {
                return await context.markRecoverableToolFailure("trimAudio requires at least startSeconds or endSeconds so the exact audio clip range is not guessed. Specify startSeconds/endSeconds or ask the user.")
            }
            let start = max(0, arguments.startSeconds ?? 0)
            if let explicitEnd = arguments.endSeconds, explicitEnd <= start {
                return await context.markRecoverableToolFailure("trimAudio received an invalid range where endSeconds (\(explicitEnd)) is less than or equal to startSeconds (\(start)). Provide a valid range with endSeconds > startSeconds.")
            }
            let end = max(start + 0.5, arguments.endSeconds ?? (start + 15.0))
            action = .trimAudio(startSeconds: start, endSeconds: end)
        case "shapeFadeCurve":
            action = .applyAudioShapedFade(
                fadeInSeconds: max(0.0, arguments.fadeInSeconds ?? 2.0),
                fadeOutSeconds: max(0.0, arguments.fadeOutSeconds ?? 3.0),
                curve: arguments.titleOrSoundHint ?? "sCurve"
            )
        case "adjustVolumeOrFade":
            action = .adjustAudioVolume(
                volumeMultiplier: Float(arguments.volumeMultiplier ?? 1.0),
                fadeInSeconds: max(0, arguments.fadeInSeconds ?? 0),
                fadeOutSeconds: max(0, arguments.fadeOutSeconds ?? 0)
            )
        case "renderWaveformPNG":
            action = .renderAudioWaveformPNG(title: arguments.titleOrSoundHint)
        case "createWaveformVideo":
            action = .createWaveformVideo(title: arguments.titleOrSoundHint)
        case "classifyAudioSounds":
            action = .classifyAudioSounds
        case "extractSoundHighlight":
            action = .extractSoundEventHighlightClip(targetSoundHint: arguments.titleOrSoundHint)
        case "createSeamlessLoop":
            action = .createSeamlessAudioLoop(
                crossfadeSeconds: max(0.1, min(arguments.crossfadeSeconds ?? 1.5, 6.0)),
                loopCount: max(1, min(arguments.repeatOrSegmentCount ?? 1, 12))
            )
        case "podcastPreset":
            action = .applyPreset(preset: .podcastVoice)
        case "extractAudio":
            let fmt = AudioOutputFormatChoice(rawValue: arguments.audioFormat?.lowercased() ?? "") ?? .m4a
            action = .extractAudio(format: fmt)
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

// 8. Pro Audio DSP, Spatial Audio, Stems, MIDI & CoreHaptics Tool (`proAudioDSP`)
nonisolated struct StudioProAudioDSPTool: Tool {
    let name = "proAudioDSP"
    let description = "Accelerate vDSP/AVAudioEngine/CoreHaptics DSP: LUFS master, comp/multiband, gate, transient, tape, exciter, bitcrush, filter/wah, phaser, M/S EQ, soft-clip, mono-bass/sub-synth, ring-mod, de-ess, hum/click, sub-bass, vocal, mod, Haas/delay/pitch/EQ/reverb, stems, MIDI."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Pro audio DSP operation.", .anyOf([
            "masterAudio", "compressAndLimit", "multiBandCompress", "applyNoiseGate", "transientShaper", "tapeSaturation", "harmonicExciter", "bitcrusher", "resonantFilter", "autoWah", "phaser", "midSideEQ", "softClipper", "monoBassAnchor", "haasWidener", "subHarmonicSynth", "ringModulator", "deEssAudio", "removeMainsHum", "repairClicksAndDC",
            "enhanceSubBass", "applyVocalEffect", "audioModulation",
            "stereoProcessor", "applyDelayEcho",
            "pitchShiftAudio", "applyAudioEQ", "applyReverb", "separateStems", "spatial3DAudio", "spectrogram",
            "beatVisualizerVideo", "audioToMIDI", "midiToAudio",
            "generateHapticsAHAP", "syncedLyricVideo", "convertToLRC"
        ]))
        var operation: String

        @Guide(description: "For masterAudio: preset. For compressAndLimit: podcast/vocal/broadcast/punchy/gentle. For audioModulation: tremolo/autoPan/chorus/flanger. For stereoProcessor: widen/mono/swapLR/leftOnly/rightOnly/karaokeCenterCancel. For applyDelayEcho: slapback/studioEcho/dubDelay/spaceEcho. For applyAudioEQ: vocalPresence/bassBoost/radioWarmth/brightAir/deEss/lowCut. For applyReverb: smallRoom/mediumHall/largeHall/cathedral/plate. For separateStems: both/vocals/instrumental. For spatial3DAudio: concertHall/studio/orbit/8d. For midiToAudio: piano/synth/strings. For generateHapticsAHAP: balanced/bass/crisp. For syncedLyricVideo: 9:16/16:9/1:1. For spectrogram: magma/viridis/inferno.")
        var presetOrMode: String?

        @Guide(description: "For masterAudio: target LUFS (-14 streaming, -16 podcast). For enhanceSubBass: boost dB (1..15). For audioModulation: rate Hz (0.1..12). For repairClicksAndDC: sensitivity (0.1..1.0). For stereoProcessor: widen factor (0.0..2.5). For pitchShiftAudio: semitones (-12..+12). For applyReverb/applyDelayEcho: wet/dry mix % (5..100).")
        var targetLUFS: Double?

        @Guide(description: "For spectrogram: frequency scale (log or linear). For enhanceSubBass: cutoff Hz (45..160). For audioModulation: depth (0.05..1.0).")
        var scale: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "masterAudio":
            action = .masterOrStyleAudio(
                preset: arguments.presetOrMode ?? "streaming",
                targetLUFS: max(-28.0, min(arguments.targetLUFS ?? -14.0, -6.0))
            )
        case "compressAndLimit":
            action = .compressAndLimitAudio(preset: arguments.presetOrMode ?? "podcast")
        case "applyNoiseGate":
            action = .applyAudioNoiseGate(
                thresholdDB: max(-70.0, min(arguments.targetLUFS ?? -40.0, -10.0)),
                attackMs: 10.0,
                releaseMs: 150.0
            )
        case "transientShaper":
            let atk = max(-1.0, min(arguments.targetLUFS ?? 0.45, 1.0))
            let sus = arguments.scale.flatMap(Double.init).map { max(-1.0, min($0, 1.0)) } ?? -0.15
            action = .applyAudioTransientShaper(attack: atk, sustain: sus)
        case "tapeSaturation":
            let rawDrive = arguments.targetLUFS ?? 0.45
            let normDrive = rawDrive > 1.0 ? (rawDrive / 100.0) : rawDrive
            let rawMix = arguments.scale.flatMap(Double.init) ?? 0.75
            let normMix = rawMix > 1.0 ? (rawMix / 100.0) : rawMix
            action = .applyAudioTapeSaturation(
                style: arguments.presetOrMode ?? "warmTape",
                drive: max(0.05, min(normDrive, 1.0)),
                mix: max(0.05, min(normMix, 1.0))
            )
        case "harmonicExciter":
            let rawDrive = arguments.targetLUFS ?? 0.5
            let normDrive = rawDrive > 1.0 ? (rawDrive / 100.0) : rawDrive
            let cutoff = arguments.scale.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 3500.0
            action = .applyAudioHarmonicExciter(
                drive: max(0.1, min(normDrive, 1.0)),
                cutoffHz: max(1200.0, min(cutoff, 12000.0)),
                mix: 0.35
            )
        case "bitcrusher":
            let bits = max(2, min(Int((arguments.targetLUFS ?? 8.0).rounded()), 16))
            let ds = max(1, min(arguments.scale.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 4, 32))
            action = .applyAudioBitcrusher(bitDepth: bits, downsampleFactor: ds, mix: 0.75)
        case "resonantFilter":
            let hz = max(60.0, min(arguments.targetLUFS ?? 1200.0, 16000.0))
            let q = max(0.4, min(arguments.scale.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 2.5, 12.0))
            action = .applyAudioResonantFilter(
                mode: arguments.presetOrMode ?? "lowpass",
                cutoffHz: hz,
                resonanceQ: q
            )
        case "multiBandCompress":
            let rawStr = arguments.targetLUFS ?? 0.72
            let normStr = rawStr > 1.0 ? (rawStr / 100.0) : rawStr
            action = .applyAudioMultiBandCompressor(
                preset: arguments.presetOrMode ?? "broadcast",
                strength: max(0.15, min(normStr, 1.0))
            )
        case "monoBassAnchor":
            let cutoff = max(50.0, min(arguments.targetLUFS ?? 120.0, 320.0))
            let sideGain = max(0.5, min(arguments.scale.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1.15, 2.0))
            action = .applyAudioMonoBassAnchor(cutoffHz: cutoff, sideGain: sideGain)
        case "autoWah":
            let sensRaw = arguments.targetLUFS ?? 0.72
            let sensNorm = sensRaw > 1.0 ? (sensRaw / 100.0) : sensRaw
            let q = max(1.2, min(arguments.scale.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 4.5, 10.0))
            action = .applyAudioAutoWahFilter(sensitivity: max(0.15, min(sensNorm, 1.0)), resonanceQ: q)
        case "haasWidener":
            let delayMs = max(3.0, min(arguments.targetLUFS ?? 14.0, 35.0))
            let mixRaw = arguments.scale.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0.75
            let mixNorm = mixRaw > 1.0 ? (mixRaw / 100.0) : mixRaw
            action = .applyAudioStereoHaasWidener(delayMs: delayMs, mix: max(0.10, min(mixNorm, 1.0)))
        case "subHarmonicSynth":
            let mixRaw = arguments.targetLUFS ?? 0.45
            let mixNorm = mixRaw > 1.0 ? (mixRaw / 100.0) : mixRaw
            let cutoff = max(55.0, min(arguments.scale.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 110.0, 180.0))
            action = .applyAudioSubHarmonicSynth(subMix: max(0.10, min(mixNorm, 1.0)), cutoffHz: cutoff)
        case "phaser":
            let rate = max(0.08, min(arguments.targetLUFS ?? 0.6, 8.0))
            let rawDepth = arguments.scale.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0.75
            let depthNorm = rawDepth > 1.0 ? (rawDepth / 100.0) : rawDepth
            let fb = arguments.presetOrMode.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0.45
            action = .applyAudioPhaserEffect(rateHz: rate, depth: max(0.10, min(depthNorm, 1.0)), feedback: max(-0.80, min(fb, 0.80)))
        case "midSideEQ":
            let cutHz = max(40.0, min(arguments.targetLUFS ?? 120.0, 400.0))
            let gains = (arguments.scale ?? "1.5,2.0,2.5")
                .split(whereSeparator: { $0 == "," || $0 == "|" || $0 == "/" })
                .compactMap { Double(String($0).trimmingCharacters(in: .whitespacesAndNewlines)) }
            let midDB = gains.first ?? 1.5
            let sideDB = gains.count > 1 ? gains[1] : 2.0
            let airDB = gains.count > 2 ? gains[2] : 2.5
            action = .applyAudioMidSideEQ(lowCutSideHz: cutHz, midGainDB: max(-12.0, min(midDB, 12.0)), sideGainDB: max(-12.0, min(sideDB, 12.0)), highShelfSideDB: max(-12.0, min(airDB, 12.0)))
        case "softClipper":
            let drive = max(0.5, min(arguments.targetLUFS ?? 6.0, 24.0))
            let ceilDB = arguments.scale.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? -0.3
            action = .applyAudioSoftClipper(driveDB: drive, ceilingDB: max(-6.0, min(ceilDB, -0.1)))
        case "ringModulator":
            let carrier = max(15.0, min(arguments.targetLUFS ?? 180.0, 2400.0))
            let mixRaw = arguments.scale.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0.65
            let mixNorm = mixRaw > 1.0 ? (mixRaw / 100.0) : mixRaw
            action = .applyAudioRingModulator(carrierHz: carrier, wetDryMix: max(0.1, min(mixNorm, 1.0)))
        case "deEssAudio":
            action = .applyAudioDeEsser(
                thresholdDB: max(-42.0, min(arguments.targetLUFS ?? -20.0, -6.0)),
                frequencyHz: 6800.0
            )
        case "removeMainsHum":
            let hz = (arguments.presetOrMode?.contains("50") == true || arguments.targetLUFS == 50.0) ? 50 : 60
            action = .removeAudioMainsHum(frequencyHz: hz)
        case "repairClicksAndDC":
            let raw = arguments.targetLUFS ?? 0.65
            let norm = raw > 1.0 ? (raw / 100.0) : raw
            action = .repairAudioDCOffsetAndClicks(sensitivity: max(0.1, min(norm, 1.0)))
        case "enhanceSubBass":
            let cutoff = arguments.scale.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 90.0
            action = .enhanceAudioSubBass(
                boostDB: max(1.0, min(arguments.targetLUFS ?? 6.0, 15.0)),
                cutoffHz: max(45.0, min(cutoff, 160.0))
            )
        case "applyVocalEffect":
            action = .applyVocalEffect(preset: arguments.presetOrMode ?? "radio")
        case "audioModulation":
            let depthRaw = arguments.scale.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0.6
            let depthNorm = depthRaw > 1.0 ? (depthRaw / 100.0) : depthRaw
            action = .applyAudioModulation(
                effect: arguments.presetOrMode ?? "chorus",
                rateHz: max(0.1, min(arguments.targetLUFS ?? 1.5, 12.0)),
                depth: max(0.05, min(depthNorm, 1.0))
            )
        case "stereoProcessor":
            action = .applyAudioStereoProcessor(
                mode: arguments.presetOrMode ?? "widen",
                width: max(0.0, min(arguments.targetLUFS ?? 1.45, 2.5))
            )
        case "applyDelayEcho":
            action = .applyAudioDelayEcho(
                preset: arguments.presetOrMode ?? "studioEcho",
                wetDryMix: max(5.0, min(arguments.targetLUFS ?? 32.0, 100.0))
            )
        case "pitchShiftAudio":
            guard let semi = arguments.targetLUFS ?? arguments.presetOrMode.flatMap({ Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }), abs(semi) >= 0.05 else {
                return await context.markRecoverableToolFailure("pitchShiftAudio requires a non-zero semitone shift in targetLUFS (e.g. +2, -3, -12..+12) so the pitch change is not guessed. Specify the desired semitones or ask the user.")
            }
            action = .pitchShiftAudio(semitones: max(-12.0, min(semi, 12.0)))
        case "applyAudioEQ":
            action = .applyAudioEQ(preset: arguments.presetOrMode ?? "vocalPresence")
        case "applyReverb":
            action = .applyAudioReverb(
                preset: arguments.presetOrMode ?? "mediumHall",
                wetDryMix: max(5.0, min(arguments.targetLUFS ?? 35.0, 100.0))
            )
        case "separateStems":
            action = .separateAudioStems(mode: arguments.presetOrMode ?? "both")
        case "spatial3DAudio":
            action = .renderSpatial3DAudio(preset: arguments.presetOrMode ?? "concertHall")
        case "spectrogram":
            action = .analyzeAudioSpectrogram(
                colorMap: arguments.presetOrMode ?? "magma",
                scale: arguments.scale ?? "log"
            )
        case "beatVisualizerVideo":
            action = .createBeatSyncedVisualizerVideo
        case "audioToMIDI":
            action = .transcribeAudioToMIDI
        case "midiToAudio":
            action = .renderMIDIToAudio(timbre: arguments.presetOrMode ?? "piano")
        case "generateHapticsAHAP":
            action = .generateHapticPatternAHAP(preset: arguments.presetOrMode ?? "balanced")
        case "syncedLyricVideo":
            action = .createSyncedLyricVideo(aspect: arguments.presetOrMode ?? "9:16")
        case "convertToLRC":
            action = .convertToLRCLyrics
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

// 9. ZIP Archive, Extract & Inspect Tool (`archiveAndRename`)
nonisolated struct StudioArchiveTool: Tool {
    let name = "bundleFilesAsZIP"
    let description = "Create a downloadable ZIP archive from workspace files, extract an attached .zip archive, or inspect its contents."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Archive operation.", .anyOf(["createZIP", "extractZIP", "inspectZIP"]))
        var operation: String?

        @Guide(description: "For createZIP: optional archive filename without extension (e.g. PhotosBundle).")
        var archiveName: String?
    }

    func call(arguments: Arguments) async throws -> String {
        switch arguments.operation {
        case "extractZIP":
            return try await context.executeAction(.extractZIPArchive)
        case "inspectZIP":
            return try await context.executeAction(.inspectZIPContents)
        case nil, "createZIP":
            return try await context.executeAction(.createZIPArchive(archiveName: arguments.archiveName))
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation ?? "")' for \(name). Choose createZIP, extractZIP, or inspectZIP.")
        }
    }
}

// 10. Batch Smart File Renamer Tool (`archiveAndRename`)
nonisolated struct StudioBatchRenameTool: Tool {
    let name = "renameFiles"
    let description = "Cleanly batch-rename all attached or generated files either with a sequential prefix/suffix/slug, or automatically by EXIF capture date and on-device Vision AI visual content / PDF title (set smartContentRename: true)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "True to auto-name files using EXIF capture date + Vision AI visual subject (for photos), PDF title, or video resolution (e.g. 2026-08-14_sunset_01.jpg).")
        var smartContentRename: Bool?

        @Guide(description: "Optional filename prefix (e.g. Project_2026, Receipt, Photo).")
        var prefix: String?

        @Guide(description: "Optional filename suffix (e.g. final, v2).")
        var suffix: String?

        @Guide(description: "Starting sequence number (default 1).")
        var startNumber: Int?

        @Guide(description: "True to convert filenames to lowercase hyphenated slugs (e.g. my-photo-01.jpg).")
        var lowercaseSlug: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        if arguments.smartContentRename == true {
            return try await context.executeAction(.smartAutoRenameFiles)
        }
        return try await context.executeAction(
            .batchRenameFiles(
                prefix: arguments.prefix,
                suffix: arguments.suffix,
                startNumber: arguments.startNumber ?? 1,
                lowercaseSlug: arguments.lowercaseSlug ?? false
            )
        )
    }
}

// 11. Named Presets & Mixed Batch Conversion Tool (`presetsAndBatch`)
nonisolated struct StudioMediaConvertTool: Tool {
    let name = "convertMedia"
    let description = "Apply a named use-case preset (Discord, YouTube, Apple HEVC, Smooth GIF, WebP, Transparent PNG, Podcast, Lossless Audio) or convert a mixed batch of videos, images, and audio together."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Preset or mixed-batch operation.", .anyOf([
            "applyPreset", "convertMixedBatch"
        ]))
        var operation: String

        @Guide(description: "For applyPreset: preset identifier.", .anyOf([
            "discordCompact", "youtubeHighQuality", "appleHEVC", "smoothGIF",
            "webImageWebP", "transparentPNG", "podcastVoice", "losslessAudio"
        ]))
        var preset: String?

        @Guide(description: "For convertMixedBatch: target video format (mp4, mov, mkv).")
        var videoFormat: String?

        @Guide(description: "For convertMixedBatch: target image format (webp, png, jpeg, heic, avif).")
        var imageFormat: String?

        @Guide(description: "For convertMixedBatch: target audio format (m4a, mp3, flac, wav, opus).")
        var audioFormat: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "convertMixedBatch":
            let vFmt = VideoOutputFormatChoice(rawValue: arguments.videoFormat?.lowercased() ?? "") ?? .mp4
            let iFmt = ImageOutputFormatChoice(rawValue: arguments.imageFormat?.lowercased() ?? "") ?? .webp
            let aFmt = AudioOutputFormatChoice(rawValue: arguments.audioFormat?.lowercased() ?? "") ?? .m4a
            action = .convertMixedBatch(videoFormat: vFmt, imageFormat: iFmt, audioFormat: aFmt)
        case "applyPreset":
            guard let preset = ConversionUseCasePreset(rawValue: arguments.preset ?? "") else {
                let valid = ConversionUseCasePreset.allCases.map(\.rawValue).joined(separator: ", ")
                return await context.markRecoverableToolFailure("applyPreset requires a valid preset (\(valid)).")
            }
            action = .applyPreset(preset: preset)
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

/// PDFKit All-Purpose PDF Editing, Rendering, Vision OCR & Security Tool
nonisolated struct StudioPDFToolsTool: Tool {
    let name = "editPDF"
    let description = "PDFKit & Vision OCR: merge, compress, render images, extract/OCR/searchable PDF, inspect, highlight, sign, headers/footers, cover page, page edit/rotate/number, watermark, metadata strip, dark mode, 2-up, or encrypt/decrypt."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "PDF operation.", .anyOf([
            "mergePDFs", "compressPDF", "renderToImages", "extractText", "ocrText", "makeSearchablePDF",
            "inspectStructure", "highlightKeywords", "signWithImage", "addHeaderFooter", "prependCoverPage",
            "extractPages", "modifyPages", "rotatePages", "addPageNumbers", "watermark",
            "stripMetadata", "darkModePDF", "twoUpHandout", "encrypt", "decrypt"
        ]))
        var operation: String

        @Guide(description: "For renderToImages: png, jpeg, or heic.")
        var imageFormat: String?

        @Guide(description: "Start page number (1-based) for extract/render/signWithImage, or page number to remove for modifyPages.")
        var startPage: Int?

        @Guide(description: "End page number (1-based) for extract/render.")
        var endPage: Int?

        @Guide(description: "For extractPages: true to split each page into a separate PDF. For modifyPages: true to reverse page order.")
        var splitOrReverse: Bool?

        @Guide(description: "For rotatePages: 90, 180, or 270.")
        var degrees: Int?

        @Guide(description: "For watermark: watermark text. For encrypt/decrypt: PDF password. For highlightKeywords: comma-separated terms. For signWithImage: corner (bottomRight/bottomLeft/topRight/topLeft). For addHeaderFooter: 'Header|Footer'. For prependCoverPage: 'Title|Subtitle|Theme'.")
        var textOrPassword: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let fmt: ThumbnailImageFormatChoice = {
            switch (arguments.imageFormat ?? "png").lowercased() {
            case "jpg", "jpeg": return .jpeg
            case "heic": return .heic
            default: return .png
            }
        }()
        let action: StudioResolvedAction
        switch arguments.operation {
        case "mergePDFs":
            action = .mergePDFs
        case "compressPDF":
            action = .compressPDF
        case "renderToImages":
            action = .renderPDFToImages(format: fmt, startPage: arguments.startPage, endPage: arguments.endPage)
        case "extractText", "ocrText":
            action = .extractPDFText(startPage: arguments.startPage, endPage: arguments.endPage)
        case "makeSearchablePDF":
            action = .makeSearchablePDF
        case "inspectStructure":
            action = .inspectPDFStructure
        case "highlightKeywords":
            let terms = (arguments.textOrPassword ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !terms.isEmpty else {
                return await context.markRecoverableToolFailure("highlightKeywords requires at least one keyword in textOrPassword (comma-separated). Provide the exact terms to highlight or ask the user.")
            }
            action = .highlightPDFKeywords(keywords: terms)
        case "signWithImage":
            let corner = arguments.textOrPassword?.trimmingCharacters(in: .whitespacesAndNewlines)
            let validCorners: Set<String> = ["bottomRight", "bottomLeft", "topRight", "topLeft"]
            action = .signPDFWithImage(
                pageNumber: arguments.startPage,
                corner: (corner.flatMap { validCorners.contains($0) ? $0 : nil }) ?? "bottomRight"
            )
        case "addHeaderFooter":
            let raw = arguments.textOrPassword ?? ""
            let parts = raw.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            let header = parts.first.flatMap { $0.isEmpty ? nil : $0 }
            let footer = parts.count > 1 ? (parts[1].isEmpty ? nil : parts[1]) : nil
            guard header != nil || footer != nil else {
                return await context.markRecoverableToolFailure("addHeaderFooter requires header and/or footer text in textOrPassword formatted as 'Header|Footer'.")
            }
            action = .addPDFHeaderFooter(headerText: header, footerText: footer)
        case "prependCoverPage":
            guard let raw = arguments.textOrPassword?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return await context.markRecoverableToolFailure("prependCoverPage requires a non-empty cover title in textOrPassword (e.g. 'Annual Report | Q4 2026 | midnight'). Provide the cover title or ask the user.")
            }
            let parts = raw.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let title = parts.first, !title.isEmpty else {
                return await context.markRecoverableToolFailure("prependCoverPage requires a non-empty cover title before '|'. Provide the cover title or ask the user.")
            }
            let subtitle = parts.count > 1 ? (parts[1].isEmpty ? nil : parts[1]) : nil
            let theme = parts.count > 2 ? (parts[2].isEmpty ? "midnight" : parts[2]) : "midnight"
            action = .prependPDFCoverPage(title: title, subtitle: subtitle, theme: theme)
        case "extractPages":
            action = .extractPDFPages(startPage: arguments.startPage, endPage: arguments.endPage, splitIndividually: arguments.splitOrReverse ?? false)
        case "modifyPages":
            guard (arguments.splitOrReverse == true) || (arguments.startPage != nil) else {
                return await context.markRecoverableToolFailure("modifyPages requires either splitOrReverse=true (to reverse page order) or startPage (1-based page number to remove). Specify which page modification to apply or ask the user.")
            }
            action = .modifyPDFPages(reverseOrder: arguments.splitOrReverse ?? false, removePageNumber: arguments.startPage)
        case "rotatePages":
            action = .rotatePDFPages(degrees: arguments.degrees ?? 90)
        case "addPageNumbers":
            action = .addPDFPageNumbers
        case "watermark":
            guard let wm = arguments.textOrPassword?.trimmingCharacters(in: .whitespacesAndNewlines), !wm.isEmpty else {
                return await context.markRecoverableToolFailure("watermark requires non-empty watermark text in textOrPassword. Provide the requested watermark text or ask the user.")
            }
            action = .watermarkPDF(text: wm)
        case "stripMetadata":
            action = .stripPDFMetadata
        case "darkModePDF":
            action = .createDarkModePDF
        case "twoUpHandout":
            action = .createPDFTwoUpHandout
        case "encrypt":
            let pwd = (arguments.textOrPassword ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pwd.isEmpty else {
                return await context.markRecoverableToolFailure("encrypt requires a non-empty textOrPassword value for the PDF password.")
            }
            action = .encryptPDF(password: pwd)
        case "decrypt":
            let pwd = (arguments.textOrPassword ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pwd.isEmpty else {
                return await context.markRecoverableToolFailure("decrypt requires a non-empty textOrPassword value for the PDF password.")
            }
            action = .decryptPDF(password: pwd)
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

/// Documents, Office (DOCX/XLSX/PPTX), Structured Configs, SQLite & Scan Tool
nonisolated struct StudioDocumentAndTextTool: Tool {
    let name = "processDocuments"
    let description = "Text, Office & data tools: read, long-text Map-Reduce analysis, find/replace, merge, diff, tabular/sentiment/metrics, redact, Markdown/DOCX/XLSX/PPTX/EPUB/CSV/JSON/config conversion, document compare/audit, SQLite, vault crypto, or scan cleanup."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Document operation.", .anyOf([
            "readText", "analyzeLongText", "findAndReplace", "mergeTextDocs", "unifiedDiff", "analyzeData", "textMetrics", "sentimentTone",
            "saveTextFile", "redactSensitiveDoc", "toMarkdown", "wordDOCX", "excelXLSX", "powerPointPPTX",
            "convertStructuredConfig", "extractTableToCSV", "extractJSON", "extractExpenseCSV",
            "compareDocuments", "auditRisksAndActions", "publishEPUB",
            "sqliteReport", "vaultEncryptDecrypt", "cleanDocumentScan"
        ]))
        var operation: String

        @Guide(description: "Target format (e.g. md, txt, pdf, html, docx, xlsx, pptx, json, yaml, toml, csv, xml, plist), vault mode (encrypt/decrypt), or valueColumn for analyzeData.")
        var targetFormatOrMode: String?

        @Guide(description: "Optional search query, find string (findAndReplace), groupColumn (analyzeData), title, table filter, or passphrase.")
        var queryOrTitle: String?

        @Guide(description: "For saveTextFile: full text/Markdown content to save. For findAndReplace: replacement string. For analyzeLongText: optional synthesis instruction.")
        var textContent: String?

        @Guide(description: "Optional slide count (for PPTX) or start line (for readText).")
        var countOrStartLine: Int?

        @Guide(description: "For cleanDocumentScan: true for monochrome B&W scan. For findAndReplace: true for case-sensitive match.")
        var monochrome: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let rawFmt = arguments.targetFormatOrMode?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyFmt = (rawFmt?.isEmpty == false) ? rawFmt : nil
        let fmt = nonEmptyFmt ?? "md"
        if arguments.operation == "analyzeLongText" {
            let requestedFmt = arguments.targetFormatOrMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let allowedExts: Set<String> = ["md", "txt", "pdf", "html"]
            let saveFile = requestedFmt.map { allowedExts.contains($0) } ?? false
            let ext = saveFile ? (requestedFmt ?? "md") : "md"
            return try await context.synthesizeLongExtractedText(
                instruction: arguments.textContent ?? context.originalPrompt,
                title: arguments.queryOrTitle ?? String(localized: "Apple Intelligence"),
                saveAsFile: saveFile,
                fileExtension: ext
            )
        }
        if arguments.operation == "saveTextFile" {
            let body = arguments.textContent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let resolvedBody: String
            if !body.isEmpty {
                resolvedBody = body
            } else {
                resolvedBody = await context.readFullExtractedText()
            }
            guard !resolvedBody.isEmpty else {
                return await context.markRecoverableToolFailure("No text content available to save. Extract or read text first, or pass textContent.")
            }
            let allowedExts: Set<String> = ["md", "txt", "pdf", "html", "srt", "vtt", "json", "csv"]
            let cleanExt = allowedExts.contains(fmt.lowercased()) ? fmt.lowercased() : "md"
            return try await context.recordTextIntelligence(
                title: arguments.queryOrTitle ?? "Studio Note",
                content: resolvedBody,
                saveAsFile: true,
                fileExtension: cleanExt
            )
        }
        let action: StudioResolvedAction
        switch arguments.operation {
        case "readText":
            action = .readTextDocument(searchQuery: arguments.queryOrTitle, startLine: arguments.countOrStartLine, lineCount: nil)
        case "findAndReplace":
            let findText = arguments.queryOrTitle ?? ""
            guard !findText.isEmpty else {
                return await context.markRecoverableToolFailure("Specify the text to find in queryOrTitle and replacement text in textContent.")
            }
            action = .replaceTextInDocument(find: findText, replaceWith: arguments.textContent ?? "", caseSensitive: arguments.monochrome ?? false)
        case "mergeTextDocs":
            action = .mergeTextDocuments
        case "unifiedDiff":
            action = .generateUnifiedDiffPatch(contextLines: max(1, min(arguments.countOrStartLine ?? 3, 12)))
        case "analyzeData":
            action = .analyzeStructuredData(groupByColumn: arguments.queryOrTitle, valueColumn: arguments.targetFormatOrMode)
        case "textMetrics":
            action = .analyzeDocumentTextMetrics
        case "sentimentTone":
            action = .analyzeDocumentSentiment
        case "toMarkdown":
            action = .convertDocumentToMarkdown
        case "wordDOCX":
            action = .createOrConvertWordDOCX(targetFormat: nonEmptyFmt ?? "docx", titleHint: arguments.queryOrTitle, promptTopic: context.originalPrompt)
        case "excelXLSX":
            action = .createOrConvertExcelXLSX(targetFormat: nonEmptyFmt ?? "xlsx", titleHint: arguments.queryOrTitle, promptTopic: context.originalPrompt)
        case "powerPointPPTX":
            action = .createOrConvertPresentationPPTX(targetFormat: nonEmptyFmt ?? "pptx", theme: "modern", slideCount: max(3, min(20, arguments.countOrStartLine ?? 8)), titleHint: arguments.queryOrTitle, promptTopic: context.originalPrompt)
        case "convertStructuredConfig":
            let allowedConfigExts: Set<String> = ["json", "yaml", "yml", "toml"]
            guard let targetCfg = nonEmptyFmt?.lowercased(), allowedConfigExts.contains(targetCfg) else {
                return await context.markRecoverableToolFailure("convertStructuredConfig requires targetFormatOrMode set to json, yaml, or toml. Specify the target config format or ask the user.")
            }
            action = .convertStructuredConfig(targetFormat: targetCfg)
        case "extractTableToCSV":
            action = .extractTableToCSV
        case "extractJSON":
            action = .extractStructuredDocumentJSON
        case "extractExpenseCSV":
            action = .extractExpenseLedgerCSV
        case "compareDocuments":
            action = .compareDocumentsWithAI
        case "auditRisksAndActions":
            action = .auditDocumentRisksAndActions
        case "publishEPUB":
            action = .publishEBookEPUB
        case "sqliteReport":
            action = .exportSQLiteStudioReport(format: nonEmptyFmt ?? "html", tableFilter: arguments.queryOrTitle)
        case "vaultEncryptDecrypt":
            let vaultMode = (nonEmptyFmt ?? "auto").lowercased()
            let allowedVaultModes: Set<String> = ["auto", "encrypt", "decrypt", "unlock", "lock"]
            guard allowedVaultModes.contains(vaultMode) else {
                return await context.markRecoverableToolFailure("vaultEncryptDecrypt requires targetFormatOrMode set to encrypt, decrypt, unlock, or auto (received '\(vaultMode)'). Specify the vault mode or ask the user.")
            }
            action = .encryptOrDecryptVault(mode: vaultMode, passphrase: arguments.queryOrTitle, hint: nil)
        case "redactSensitiveDoc":
            action = .redactSensitiveDocument
        case "cleanDocumentScan":
            action = .enhanceCleanDocumentScan(monochrome: arguments.monochrome ?? false)
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

/// Apple Speech, Subtitles (SRT/VTT/ASS), On-Device Translation & TTS Tool
nonisolated struct StudioSpeechAndSubtitlesTool: Tool {
    let name = "speechAndSubtitles"
    let description = "Speech & Translation: transcribe, SRT subtitles & editing, translation, TTS speech, briefings/podcasts, audiograms, or chapters."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Speech/subtitle operation.", .anyOf([
            "transcribeSpeech", "generateSubtitlesSRT", "editSubtitles", "translate",
            "synthesizeSpeech", "spokenBriefing", "twoHostPodcast", "audiogramQuoteVideo", "chaptersAndBrief"
        ]))
        var operation: String

        @Guide(description: "BCP-47 language code or language name (e.g. ko-KR, en-US, ja-JP, Korean, English).")
        var language: String?

        @Guide(description: "For editSubtitles: mode (convert, shift, strip, polish) and/or target format (srt, vtt, ass).")
        var modeOrFormat: String?

        @Guide(description: "For editSubtitles shift: seconds to shift (+/-). Positive delays subtitles.")
        var shiftSeconds: Double?

        @Guide(description: "For translate: true to produce bilingual subtitles.")
        var bilingualSubtitles: Bool?

        @Guide(description: "For synthesizeSpeech: text to speak.")
        var speechText: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "transcribeSpeech":
            action = .transcribeSpeech(languageCode: arguments.language)
        case "generateSubtitlesSRT":
            action = .generateSubtitlesSRT(languageCode: arguments.language)
        case "editSubtitles":
            let raw = (arguments.modeOrFormat ?? "srt").lowercased()
            let isFmt = ["srt", "vtt", "ass"].contains(raw)
            let mode = isFmt ? "convert" : raw
            let targetFmt = isFmt ? raw : "srt"
            if mode == "shift" && (arguments.shiftSeconds == nil || arguments.shiftSeconds == 0) {
                return await context.markRecoverableToolFailure("editSubtitles in 'shift' mode requires a non-zero shiftSeconds value (e.g. +1.5 or -0.8). Provide the timing offset or ask the user.")
            }
            action = .createOrEnhanceSubtitles(
                mode: mode,
                targetFormat: targetFmt,
                targetLanguage: arguments.language,
                shiftSeconds: arguments.shiftSeconds ?? 0,
                promptTopic: context.originalPrompt
            )
        case "translate":
            guard let targetLang = arguments.language?.trimmingCharacters(in: .whitespacesAndNewlines), !targetLang.isEmpty else {
                return await context.markRecoverableToolFailure("translate requires a non-empty target language code in language (e.g. en, ko, ja, es, fr, de). Specify the target language or ask the user.")
            }
            action = .translateFileWithAppleTranslation(
                targetLanguage: targetLang,
                bilingualSubtitles: arguments.bilingualSubtitles ?? false
            )
        case "synthesizeSpeech":
            action = .synthesizeSpeechAudio(
                text: arguments.speechText ?? context.originalPrompt,
                languageCode: arguments.language
            )
        case "spokenBriefing":
            action = .generateSpokenAudioBriefing
        case "twoHostPodcast":
            action = .generateTwoHostAIPodcast
        case "audiogramQuoteVideo":
            action = .createAudiogramQuoteVideo
        case "chaptersAndBrief":
            action = .generateMediaChaptersAndBrief
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

/// Creative, 3D Spatial (USDZ/STL), Vision Pose HUD, Color Swatch & Interactive HTML Tool
nonisolated struct StudioCreativeAnd3DTool: Tool {
    let name = "creativeStudio"
    let description = "Creative, 3D & HTML: USDZ/STL 3D, pose HUD, depth/gradient posters, intro MP4, GPX, ASE swatches, invisible seal, MusicXML, or interactive HTML pages."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Creative operation.", .anyOf([
            "spatial3DUSDZ", "sculpt3DSTL", "bodyPoseHUD", "depthCoverPoster", "gradientPoster", "introTitleVideo",
            "gpsRouteGPX", "colorSwatchASE", "invisibleSeal", "musicXMLScore",
            "interactiveBriefingHTML", "interactiveDashboardHTML",
            "studySheetHTML", "travelJournalHTML", "brandColorSystemHTML"
        ]))
        var operation: String

        @Guide(description: "Optional title, headline, message, or style hint.")
        var titleOrHint: String?

        @Guide(description: "Optional subtitle, mode (embed/inspect for seal; relief/lithophane for STL), or aspect ratio.")
        var subtitleOrMode: String?

        @Guide(description: "Optional count (swatch count, transpose semitones, STL width in mm, or introTitleVideo duration in seconds).")
        var numericOption: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "spatial3DUSDZ":
            action = .generateSpatial3DUSDZ
        case "sculpt3DSTL":
            action = .sculptImageTo3DSTL(
                mode: arguments.subtitleOrMode ?? "relief",
                widthMM: Double(max(20, min(300, arguments.numericOption ?? 100))),
                maxDepthMM: 6.0,
                isolateSubject: false
            )
        case "bodyPoseHUD":
            action = .analyzeBodyPoseBiomechanics(style: arguments.titleOrHint ?? "biomechanics")
        case "depthCoverPoster":
            action = .generateDepthCoverPoster(headline: arguments.titleOrHint, subtitle: arguments.subtitleOrMode)
        case "gradientPoster":
            guard let posterTitle = arguments.titleOrHint?.trimmingCharacters(in: .whitespacesAndNewlines), !posterTitle.isEmpty else {
                return await context.markRecoverableToolFailure("gradientPoster requires a non-empty title in titleOrHint. Provide the poster headline or ask the user.")
            }
            action = .createGradientPoster(
                title: posterTitle,
                subtitle: arguments.subtitleOrMode,
                aspectRatio: "4:5",
                theme: "editorial"
            )
        case "introTitleVideo":
            guard let introTitle = arguments.titleOrHint?.trimmingCharacters(in: .whitespacesAndNewlines), !introTitle.isEmpty else {
                return await context.markRecoverableToolFailure("introTitleVideo requires a non-empty title in titleOrHint. Provide the intro title text or ask the user.")
            }
            action = .createIntroTitleVideo(
                title: introTitle,
                subtitle: arguments.subtitleOrMode,
                aspectRatio: "16:9",
                theme: "sunset",
                durationSeconds: Double(max(2, min(arguments.numericOption ?? 5, 20)))
            )
        case "gpsRouteGPX":
            action = .generateGeospatialRouteGPX
        case "colorSwatchASE":
            action = .extractColorSwatchASE(swatchCount: max(3, min(16, arguments.numericOption ?? 8)))
        case "invisibleSeal":
            action = .applyOrInspectInvisibleImageSeal(
                mode: arguments.subtitleOrMode ?? "embed",
                message: arguments.titleOrHint,
                author: nil
            )
        case "musicXMLScore":
            action = .generateMusicXMLScore(titleHint: arguments.titleOrHint, transposeSemitones: arguments.numericOption ?? 0)
        case "interactiveBriefingHTML":
            action = .generateInteractiveBriefingHTML
        case "interactiveDashboardHTML":
            action = .generateInteractiveDataDashboardHTML
        case "studySheetHTML":
            action = .generateInteractiveStudySheetHTML
        case "travelJournalHTML":
            action = .generateTravelPhotoJournalHTML
        case "brandColorSystemHTML":
            action = .generateBrandColorSystemHTML
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

/// Interactive Apple Native Media AI Labs (`mediaAILab`) — ShazamKit, Speech Diarization, Vision Relight/Coach/FaceCast/Highlights, Spatial Soundstage, Beat Grid & CBZ
nonisolated struct StudioMediaAILabTool: Tool {
    let name = "mediaAILab"
    let description = "Media AI labs: Shazam audio ID, diarization, relighting, photo coaching, face cast, best-shot curation, EXIF forensics, privacy lab, parallax, video highlights/chapters, vocal/sound/beat labs, show notes, or CBZ."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Media AI lab operation.", .anyOf([
            "photoCoach", "relightStudio", "bestShotCurator", "faceCast", "exifForensics",
            "privacyShieldLab", "parallaxCard", "spatialParallaxHTML", "videoHighlights",
            "paceDirector", "smartChapters", "audioID", "speechDiarize", "vocalIQ",
            "soundRadar", "spatialSoundstage", "beatGrid", "soundscape",
            "podcastShowNotesHTML", "comicCBZ"
        ]))
        var operation: String

        @Guide(description: "Optional title or focus hint (for comicCBZ title or lab prompt focus).")
        var titleOrHint: String?

        @Guide(description: "For comicCBZ: true for right-to-left manga reading order.")
        var isMangaRTL: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let topic = arguments.titleOrHint ?? context.originalPrompt
        let action: StudioResolvedAction
        switch arguments.operation {
        case "photoCoach":
            action = .createOrInspectPhotoCoach(promptTopic: topic)
        case "relightStudio":
            action = .createOrInspectRelightStudio(promptTopic: topic)
        case "bestShotCurator":
            action = .createOrInspectBestShot(promptTopic: topic)
        case "faceCast":
            action = .createOrInspectFaceCast(promptTopic: topic)
        case "exifForensics":
            action = .createOrInspectExifForensics(promptTopic: topic)
        case "privacyShieldLab":
            action = .createOrInspectPrivacyShield(promptTopic: topic)
        case "parallaxCard":
            action = .createOrInspectParallaxCard(promptTopic: topic)
        case "spatialParallaxHTML":
            action = .generateSpatialParallaxCardHTML
        case "videoHighlights":
            action = .createOrInspectVideoHighlights(promptTopic: topic)
        case "paceDirector":
            action = .createOrInspectPaceDirector(promptTopic: topic)
        case "smartChapters":
            action = .createOrInspectSmartChapters(promptTopic: topic)
        case "audioID":
            action = .createOrInspectAudioID(promptTopic: topic)
        case "speechDiarize":
            action = .createOrInspectSpeechDiarize(promptTopic: topic)
        case "vocalIQ":
            action = .createOrInspectVocalIQ(promptTopic: topic)
        case "soundRadar":
            action = .createOrInspectSoundRadar(promptTopic: topic)
        case "spatialSoundstage":
            action = .createOrInspectSpatialSoundstage(promptTopic: topic)
        case "beatGrid":
            action = .createOrInspectBeatGrid(promptTopic: topic)
        case "soundscape":
            action = .createOrInspectSoundscape(promptTopic: topic)
        case "podcastShowNotesHTML":
            action = .generateInteractivePodcastShowNotesHTML
        case "comicCBZ":
            action = .createOrInspectComicCBZ(titleHint: arguments.titleOrHint, isMangaRTL: arguments.isMangaRTL ?? false)
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

/// Design, Motion, Shader, CAD & Music Lead-Sheet Lab (`designAndMotionLab`)
nonisolated struct StudioDesignAndMotionLabTool: Tool {
    let name = "designAndMotionLab"
    let description = "Design, motion, shader & CAD: Image Playground art, UI audit, design tokens, contrast/color/gradients, kinetic poster, icon kit, font specimen, Lottie, Metal/PBR shaders, DXF, G-code, or ChordPro."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Design/motion operation.", .anyOf([
            "imagePlaygroundArt", "uiDesignAuditHTML", "designTokens", "contrastLab", "colorHarmony",
            "meshGradient", "kineticPoster", "appIconKit", "fontSpecimen", "lottieAnimation",
            "metalShader", "materialXPBR", "dxfBlueprint", "gcodeLab", "chordProSheet"
        ]))
        var operation: String

        @Guide(description: "Optional concept, mood, finish, shader style, preset, or title hint.")
        var styleOrHint: String?

        @Guide(description: "Optional target format (css, json, swift, svg, pdf, html, cho) or Image Playground style (illustration, animation, sketch) or primary hex color.")
        var formatOrStyle: String?

        @Guide(description: "Optional numeric option (Lottie FPS 15-60, or ChordPro transpose semitones -12...12).")
        var numericOption: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let topic = arguments.styleOrHint ?? context.originalPrompt
        let fmt = arguments.formatOrStyle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "json"
        let action: StudioResolvedAction
        switch arguments.operation {
        case "imagePlaygroundArt":
            action = .generateImagePlaygroundArt(
                concept: arguments.styleOrHint ?? context.originalPrompt,
                style: arguments.formatOrStyle ?? "illustration"
            )
        case "uiDesignAuditHTML":
            action = .generateUIDesignAuditHTML
        case "designTokens":
            action = .extractOrGenerateDesignTokens(targetFormat: fmt, promptTopic: topic)
        case "contrastLab":
            action = .createOrInspectContrastLab(promptTopic: topic)
        case "colorHarmony":
            action = .createOrInspectHarmonyLab(promptTopic: topic)
        case "meshGradient":
            action = .createOrInspectMeshGradient(moodHint: arguments.styleOrHint, promptTopic: topic)
        case "kineticPoster":
            action = .createOrInspectKineticPoster(promptTopic: topic)
        case "appIconKit":
            action = .createOrInspectAppIconKit(promptTopic: topic)
        case "fontSpecimen":
            action = .generateFontSpecimenStudio
        case "lottieAnimation":
            let hex = arguments.formatOrStyle.flatMap { $0.hasPrefix("#") ? $0 : nil }
            action = .createOrCustomizeLottieAnimation(
                preset: arguments.styleOrHint,
                fps: max(15, min(arguments.numericOption ?? 30, 60)),
                primaryHex: hex,
                promptTopic: topic
            )
        case "metalShader":
            action = .generateOrInspectMetalShader(styleHint: arguments.styleOrHint, promptTopic: topic)
        case "materialXPBR":
            action = .synthesizeOrInspectMaterialX(finishHint: arguments.styleOrHint, promptTopic: topic)
        case "dxfBlueprint":
            action = .createOrInspectDXFBlueprint(targetFormat: fmt, promptTopic: topic)
        case "gcodeLab":
            action = .analyzeOrGenerateGCode(promptTopic: topic)
        case "chordProSheet":
            action = .generateOrConvertChordPro(
                targetFormat: fmt,
                transposeSemitones: max(-12, min(arguments.numericOption ?? 0, 12)),
                titleHint: arguments.styleOrHint,
                promptTopic: topic
            )
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

/// Developer, Diagram, Schema, Security & Data Sandbox Lab (`devAndDataLab`)
nonisolated struct StudioDevAndDataLabTool: Tool {
    let name = "devAndDataLab"
    let description = "Dev, diagram & data labs: JS code, TabularData/tables, file X-ray, architecture/Mermaid/Excalidraw diagrams, regex, cron, SQL/GraphQL/Protobuf/HTTP/config specs, HAR/X.509 audit, Jupyter, plist, EML, or math."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Dev/data lab operation.", .anyOf([
            "codeForge", "dataScope", "tableForge", "fileXRay", "codeArchitectureHTML",
            "mermaidDiagram", "excalidrawDiagram", "regexLab", "cronSchedule", "sqlSchema",
            "httpCollection", "graphqlSchema", "protobufSchema", "configSpec", "harAudit",
            "certificateLab", "jupyterNotebook", "plistOrCatalog", "emailEML", "mathLab"
        ]))
        var operation: String

        @Guide(description: "Optional target format (json, yaml, xml, html, md, py, svg, pem, der, openapi) or diagram type (flowchart, sequence, class, er, gantt).")
        var formatOrType: String?

        @Guide(description: "Optional mode (audit, sanitize, summary, extractAttachments, openapi) or prompt focus.")
        var modeOrHint: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let topic = arguments.modeOrHint ?? context.originalPrompt
        let fmt = arguments.formatOrType?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "json"
        let mode = arguments.modeOrHint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "audit"
        let action: StudioResolvedAction
        switch arguments.operation {
        case "codeForge":
            action = .createOrInspectCodeForge(promptTopic: topic)
        case "dataScope":
            action = .createOrInspectDataScope(promptTopic: topic)
        case "tableForge":
            action = .createOrInspectTableForge(promptTopic: topic)
        case "fileXRay":
            action = .createOrInspectFileXRay(promptTopic: topic)
        case "codeArchitectureHTML":
            action = .generateCodeArchitectureBlueprintHTML
        case "mermaidDiagram":
            action = .createOrInspectMermaidDiagram(diagramType: arguments.formatOrType ?? "flowchart", promptTopic: topic)
        case "excalidrawDiagram":
            action = .createOrConvertExcalidrawDiagram(targetFormat: fmt, promptTopic: topic)
        case "regexLab":
            action = .createOrInspectRegexLab(promptTopic: topic)
        case "cronSchedule":
            action = .createOrInspectCronSchedule(promptTopic: topic)
        case "sqlSchema":
            action = .createOrInspectSQLSchema(promptTopic: topic)
        case "httpCollection":
            action = .createOrInspectHTTPCollection(promptTopic: topic)
        case "graphqlSchema":
            action = .generateOrInspectGraphQLSchema(promptTopic: topic)
        case "protobufSchema":
            action = .createOrInspectProtobufSchema(promptTopic: topic)
        case "configSpec":
            action = .createOrInspectConfigSpec(mode: mode, targetFormat: fmt, promptTopic: topic)
        case "harAudit":
            action = .auditOrSanitizeHARTrace(mode: mode)
        case "certificateLab":
            action = .inspectOrConvertCertificate(targetFormat: fmt)
        case "jupyterNotebook":
            action = .processOrCreateJupyterNotebook(targetFormat: fmt, promptTopic: topic)
        case "plistOrCatalog":
            action = .convertOrAuditPlistOrCatalog(targetFormat: fmt)
        case "emailEML":
            action = .processEmailEML(mode: mode)
        case "mathLab":
            action = .createOrInspectMathLab(promptTopic: topic)
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

/// Knowledge, Multi-Document Research, Study & Workflow Lab (`knowledgeAndResearchLab`)
nonisolated struct StudioKnowledgeLabTool: Tool {
    let name = "knowledgeAndResearchLab"
    let description = "Research & study labs: research/decision matrices, knowledge graph, semantic atlas, clause X-ray, action/kanban/timeline hubs, writing style, receipt split, share draft, Anki, OPML, bibliography, LaTeX, RSS, or calendar extract."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Knowledge/research operation.", .anyOf([
            "researchMatrix", "knowledgeGraphHTML", "semanticAtlas", "decisionMatrix", "clauseXRay",
            "actionHub", "kanbanBoardHTML", "timelineLab", "writingStyleLab", "receiptSplitter",
            "draftShareMessage", "ankiDeck", "mindMapOPML", "bibliography", "latexPaper",
            "rssFeed", "extractCalendarEvent"
        ]))
        var operation: String

        @Guide(description: "Optional title, tone hint (professional/friendly/concise), or focus topic.")
        var titleOrHint: String?

        @Guide(description: "Optional target format (opml, md, bib, ris, tex, pdf, html, xml, rss) or citation style (APA, MLA, IEEE).")
        var formatOrStyle: String?

        @Guide(description: "Optional card count for ankiDeck (5-40, default 12).")
        var count: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let topic = arguments.titleOrHint ?? context.originalPrompt
        let fmt = arguments.formatOrStyle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "html"
        let action: StudioResolvedAction
        switch arguments.operation {
        case "researchMatrix":
            action = .synthesizeMultiDocumentResearchMatrix
        case "knowledgeGraphHTML":
            action = .generateInteractiveKnowledgeGraphHTML
        case "semanticAtlas":
            action = .createOrInspectSemanticAtlas(promptTopic: topic)
        case "decisionMatrix":
            action = .createOrInspectDecisionMatrix(promptTopic: topic)
        case "clauseXRay":
            action = .createOrInspectClauseXRay(promptTopic: topic)
        case "actionHub":
            action = .createOrInspectActionHub(promptTopic: topic)
        case "kanbanBoardHTML":
            action = .generateInteractiveKanbanHTML
        case "timelineLab":
            action = .createOrInspectTimeline(promptTopic: topic)
        case "writingStyleLab":
            action = .createOrInspectStyleLab(promptTopic: topic)
        case "receiptSplitter":
            action = .createOrInspectReceiptLedger(promptTopic: topic)
        case "draftShareMessage":
            action = .draftShareMessage(toneHint: arguments.titleOrHint)
        case "ankiDeck":
            action = .generateAnkiFlashcardDeck(
                deckTitle: arguments.titleOrHint,
                cardCount: max(5, min(arguments.count ?? 12, 40)),
                promptTopic: topic
            )
        case "mindMapOPML":
            action = .createOrConvertMindMapOPML(targetFormat: fmt, titleHint: arguments.titleOrHint, promptTopic: topic)
        case "bibliography":
            action = .extractOrConvertBibliography(targetFormat: fmt, citationStyle: arguments.formatOrStyle ?? "APA", promptTopic: topic)
        case "latexPaper":
            action = .generateOrConvertLaTeX(targetFormat: fmt, titleHint: arguments.titleOrHint, promptTopic: topic)
        case "rssFeed":
            action = .buildOrParseRSSFeed(targetFormat: fmt, titleHint: arguments.titleOrHint, authorHint: nil, promptTopic: topic)
        case "extractCalendarEvent":
            action = .extractCalendarEventFromContent
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

/// Charts, Apple Calendar/Contact/Wallet Passes & Visual Cards Tool (`templatesAndUtilities`)
nonisolated struct StudioChartsAndCardsTool: Tool {
    let name = "chartsAndCards"
    let description = "Charts, passes & cards (0 files OK): bar/pie/line charts, calendar ICS, vCard, Wallet pass, quote/business/multi-QR cards, social carousels, or mind maps."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Chart/card/pass operation.", .anyOf([
            "barChart", "pieChart", "lineChart", "calendarICS", "contactVCard", "walletPassPKPass",
            "quoteCardPNG", "businessCardPNG", "multiQRLinkCard", "socialCarouselPNGs", "mindMapDiagram"
        ]))
        var operation: String

        @Guide(description: "Primary title, full name, quote text, or central topic.")
        var titleOrName: String?

        @Guide(description: "Optional subtitle, author, organization, location, or Wallet pass style (eventTicket/boardingPass/coupon/generic).")
        var subtitleOrOrg: String?

        @Guide(description: "Optional labels, slide headlines, branch names, or calendar/contact fields (for calendarICS: [startISO, endISO, notes]; for contactVCard/businessCardPNG: [jobTitle, phone, email, website]).")
        var labelsOrItems: [String]?

        @Guide(description: "Optional secondary strings (URLs for multiQRLinkCard, or slide bodies for socialCarouselPNGs).")
        var secondaryItems: [String]?

        @Guide(description: "For barChart/pieChart/lineChart: numeric values matching labelsOrItems.")
        var values: [Double]?

        @Guide(description: "Optional visual theme (sunset, ocean, midnight, emerald, light) or aspect ratio (1:1, 4:5, 9:16, 16:9).")
        var themeOrAspect: String?

        @Guide(description: "For barChart: true for horizontal bars.")
        var horizontal: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let title = arguments.titleOrName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? arguments.titleOrName!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "Studio"
        let theme = arguments.themeOrAspect ?? "midnight"
        let labels = arguments.labelsOrItems ?? []
        let secondaries = arguments.secondaryItems ?? []
        let vals = arguments.values ?? []
        let action: StudioResolvedAction
        switch arguments.operation {
        case "barChart":
            guard !labels.isEmpty && !vals.isEmpty else {
                return await context.markRecoverableToolFailure("barChart requires non-empty labels and values arrays.")
            }
            action = .generateDataChart(title: title, labels: labels, values: vals, horizontal: arguments.horizontal ?? false)
        case "pieChart":
            guard !labels.isEmpty && !vals.isEmpty else {
                return await context.markRecoverableToolFailure("pieChart requires non-empty labels and values arrays.")
            }
            action = .generatePieChart(title: title, labels: labels, values: vals)
        case "lineChart":
            guard !labels.isEmpty && !vals.isEmpty else {
                return await context.markRecoverableToolFailure("lineChart requires non-empty labels and values arrays.")
            }
            action = .generateLineChart(title: title, labels: labels, values: vals)
        case "calendarICS":
            guard let eventTitle = arguments.titleOrName?.trimmingCharacters(in: .whitespacesAndNewlines), !eventTitle.isEmpty else {
                return await context.markRecoverableToolFailure("calendarICS requires a non-empty event title in titleOrName. Provide the event title or ask the user.")
            }
            let startISO = labels.first ?? ISO8601DateFormatter().string(from: .now)
            let endISO = labels.count > 1 ? labels[1] : nil
            let notes = labels.count > 2 ? labels[2] : nil
            action = .createCalendarICS(title: eventTitle, startISO: startISO, endISO: endISO, location: arguments.subtitleOrOrg, notes: notes)
        case "contactVCard":
            guard let fullName = arguments.titleOrName?.trimmingCharacters(in: .whitespacesAndNewlines), !fullName.isEmpty else {
                return await context.markRecoverableToolFailure("contactVCard requires a non-empty contact name in titleOrName. Provide the full name or ask the user.")
            }
            action = .createContactVCard(
                fullName: fullName,
                organization: arguments.subtitleOrOrg,
                title: labels.first,
                phone: labels.count > 1 ? labels[1] : nil,
                email: labels.count > 2 ? labels[2] : nil,
                website: labels.count > 3 ? labels[3] : nil,
                notes: labels.count > 4 ? labels[4] : nil
            )
        case "walletPassPKPass":
            action = .createWalletPassPKPass(styleHint: arguments.subtitleOrOrg, titleHint: arguments.titleOrName, promptContext: context.originalPrompt)
        case "quoteCardPNG":
            guard let quoteText = arguments.titleOrName?.trimmingCharacters(in: .whitespacesAndNewlines), !quoteText.isEmpty else {
                return await context.markRecoverableToolFailure("quoteCardPNG requires non-empty quote text in titleOrName. Provide the quote or ask the user.")
            }
            let aspect = ["1:1", "4:5", "9:16", "16:9"].contains(theme) ? theme : "1:1"
            action = .createQuoteCardPNG(quote: quoteText, author: arguments.subtitleOrOrg, aspectRatio: aspect, theme: aspect == theme ? "midnight" : theme)
        case "businessCardPNG":
            guard let fullName = arguments.titleOrName?.trimmingCharacters(in: .whitespacesAndNewlines), !fullName.isEmpty else {
                return await context.markRecoverableToolFailure("businessCardPNG requires a non-empty person name in titleOrName. Provide the full name or ask the user.")
            }
            action = .createVisualBusinessCardPNG(
                fullName: fullName,
                title: labels.first,
                organization: arguments.subtitleOrOrg,
                phone: labels.count > 1 ? labels[1] : nil,
                email: labels.count > 2 ? labels[2] : nil,
                website: labels.count > 3 ? labels[3] : nil,
                theme: theme
            )
        case "multiQRLinkCard":
            guard !labels.isEmpty || !secondaries.isEmpty else {
                return await context.markRecoverableToolFailure("multiQRLinkCard requires at least one entry in labels or secondaries (URLs).")
            }
            action = .createMultiQRLinkCard(title: title, subtitle: arguments.subtitleOrOrg, labels: labels.isEmpty ? secondaries : labels, urls: secondaries.isEmpty ? labels : secondaries, theme: theme)
        case "socialCarouselPNGs":
            let cleanedTitle = arguments.titleOrName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let slides = !labels.isEmpty ? labels : (cleanedTitle.map { $0.isEmpty ? [] : [$0] } ?? [])
            guard !slides.isEmpty else {
                return await context.markRecoverableToolFailure("socialCarouselPNGs requires non-empty slide headlines in labelsOrItems (or a headline in titleOrName). Provide slide topics or ask the user.")
            }
            action = .createSocialCarouselPNGs(slideHeadlines: slides, slideBodies: secondaries, theme: theme)
        case "mindMapDiagram":
            guard !labels.isEmpty else {
                return await context.markRecoverableToolFailure("mindMapDiagram requires a non-empty labels array of branch topics.")
            }
            action = .createMindMapDiagram(centralTopic: title, branches: labels, theme: theme)
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}

/// Printable PDF Templates & Infographics Tool (`templatesAndUtilities`)
nonisolated struct StudioPDFTemplatesTool: Tool {
    let name = "pdfTemplates"
    let description = "Printable PDFs & infographics (0 files OK): slides, invoices, checklists, flashcards, resumes, certificates, timelines, comparison matrices, notes, or weekly planners."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "PDF template operation.", .anyOf([
            "slidesPDF", "invoicePDF", "checklistPDF", "flashcardsPDF", "resumePDF",
            "certificatePDF", "timelineInfographic", "comparisonMatrix", "notesTemplatePDF", "weeklyPlannerPDF"
        ]))
        var operation: String

        @Guide(description: "Primary title, full name, recipient name, or week title.")
        var title: String?

        @Guide(description: "Optional subtitle, headline, award title, issuer, or currency code (KRW/USD).")
        var subtitleOrMeta: String?

        @Guide(description: "Primary string list: slide titles, invoice item names, checklist items, flashcard questions, resume section titles, timeline dates, or comparison option names.")
        var primaryList: [String]?

        @Guide(description: "Secondary string list: slide bullets, flashcard answers, resume section bodies, timeline events, or comparison criteria.")
        var secondaryList: [String]?

        @Guide(description: "Optional tertiary list: comparison matrix rows or extra metadata ([issuer, client, notes] for invoice; [contactLine, summary] for resume; [description, issuer, date] for certificate).")
        var extraList: [String]?

        @Guide(description: "For invoicePDF: numeric amounts matching primaryList.")
        var amounts: [Double]?

        @Guide(description: "Optional theme (midnight, ocean, sunset, emerald, light) or notes style (lined, grid, dot, cornell).")
        var themeOrStyle: String?

        @Guide(description: "For notesTemplatePDF: page count (1-20, default 4).")
        var pageCount: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let cleanTitle = arguments.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? arguments.title!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "Studio Document"
        let primary = arguments.primaryList ?? []
        let secondary = arguments.secondaryList ?? []
        let extra = arguments.extraList ?? []
        let theme = arguments.themeOrStyle ?? "midnight"
        let action: StudioResolvedAction
        switch arguments.operation {
        case "slidesPDF":
            guard !primary.isEmpty else {
                return await context.markRecoverableToolFailure("slidesPDF requires a non-empty primary array of slide titles.")
            }
            action = .createPresentationSlidesPDF(deckTitle: cleanTitle, subtitle: arguments.subtitleOrMeta, slideTitles: primary, slideBullets: secondary, theme: theme)
        case "invoicePDF":
            guard !primary.isEmpty, let amounts = arguments.amounts, !amounts.isEmpty else {
                return await context.markRecoverableToolFailure("invoicePDF requires non-empty primary (item names) and amounts arrays.")
            }
            action = .createInvoicePDF(
                title: cleanTitle,
                issuer: extra.first,
                client: extra.count > 1 ? extra[1] : nil,
                itemNames: primary,
                itemAmounts: amounts,
                currency: arguments.subtitleOrMeta ?? "USD",
                notes: extra.count > 2 ? extra[2] : nil
            )
        case "checklistPDF":
            guard !primary.isEmpty else {
                return await context.markRecoverableToolFailure("checklistPDF requires a non-empty primary array of checklist items.")
            }
            action = .createChecklistPDF(title: cleanTitle, items: primary, subtitle: arguments.subtitleOrMeta)
        case "flashcardsPDF":
            guard !primary.isEmpty && !secondary.isEmpty else {
                return await context.markRecoverableToolFailure("flashcardsPDF requires non-empty primary (questions) and secondary (answers) arrays.")
            }
            action = .createFlashcardsPDF(title: cleanTitle, questions: primary, answers: secondary)
        case "resumePDF":
            guard !primary.isEmpty else {
                return await context.markRecoverableToolFailure("resumePDF requires a non-empty primary array of resume section titles.")
            }
            action = .createResumeProfilePDF(
                fullName: cleanTitle,
                headline: arguments.subtitleOrMeta,
                contactLine: extra.first,
                summary: extra.count > 1 ? extra[1] : nil,
                sectionTitles: primary,
                sectionBodies: secondary
            )
        case "certificatePDF":
            guard let recipient = arguments.title?.trimmingCharacters(in: .whitespacesAndNewlines), !recipient.isEmpty else {
                return await context.markRecoverableToolFailure("certificatePDF requires a non-empty recipient name in title. Provide the recipient name or ask the user.")
            }
            action = .createCertificateAwardPDF(
                recipientName: recipient,
                awardTitle: arguments.subtitleOrMeta ?? "Certificate of Achievement",
                descriptionText: extra.first,
                issuer: extra.count > 1 ? extra[1] : nil,
                dateText: extra.count > 2 ? extra[2] : nil
            )
        case "timelineInfographic":
            guard !primary.isEmpty && !secondary.isEmpty else {
                return await context.markRecoverableToolFailure("timelineInfographic requires non-empty primary (dates/phases) and secondary (events) arrays.")
            }
            action = .createTimelineInfographic(title: cleanTitle, dates: primary, events: secondary, theme: theme)
        case "comparisonMatrix":
            guard !primary.isEmpty && !secondary.isEmpty else {
                return await context.markRecoverableToolFailure("comparisonMatrix requires non-empty primary (option names) and secondary (criteria) arrays.")
            }
            action = .createComparisonMatrix(title: cleanTitle, optionNames: primary, criteria: secondary, rows: extra, theme: theme)
        case "notesTemplatePDF":
            action = .createNotesTemplatePDF(title: arguments.title, style: arguments.themeOrStyle ?? "lined", pageCount: max(1, min(arguments.pageCount ?? 4, 20)))
        case "weeklyPlannerPDF":
            action = .createWeeklyPlannerPDF(weekTitle: arguments.title, theme: theme)
        default:
            return await context.markRecoverableToolFailure("Unknown operation '\(arguments.operation)' for \(name). Choose a valid operation from the tool schema.")
        }
        return try await context.executeAction(action)
    }
}


#endif
