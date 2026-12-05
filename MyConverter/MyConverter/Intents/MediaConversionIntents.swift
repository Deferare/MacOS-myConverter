import AppIntents
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - App Intents

struct ConvertVideoIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Convert Video"
    static let description = IntentDescription(
        "Converts one or more video files (such as MOV, MP4, MKV, WebM, AVI) to another video format or animated GIF using MyConverter. Uses lossless stream copy automatically when only changing the container format.",
        categoryName: "Video",
        searchKeywords: ["video", "convert", "mp4", "mov", "mkv", "webm", "gif", "compress", "remux"],
        resultValueName: "Converted Video Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video Files",
        description: "One or more video files to convert.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Format",
        description: "Target output container format (MP4, MOV, MKV, WebM, or GIF).",
        default: .mp4
    )
    var outputFormat: VideoOutputFormatChoice

    @Parameter(
        title: "Resolution",
        description: "Target output resolution. Keep Original to avoid resizing.",
        default: .original
    )
    var resolution: MediaResolutionChoice

    @Parameter(
        title: "Quality",
        description: "Encoding quality preset from Best to Small File.",
        default: .best
    )
    var quality: VideoQualityChoice

    @Parameter(
        title: "Frame Rate",
        description: "Target frame rate in FPS. Keep Original to preserve the source frame rate.",
        default: .original
    )
    var frameRate: VideoFrameRateChoice

    @Parameter(
        title: "GIF Speed",
        description: "Playback speed multiplier (0.5x to 3.0x) when converting to GIF.",
        default: .x1_5
    )
    var gifPlaybackSpeed: GIFSpeedChoice

    static var parameterSummary: some ParameterSummary {
        Switch(\.$outputFormat) {
            Case(.gif) {
                Summary("Convert \(\.$inputFiles) to \(\.$outputFormat)") {
                    \.$resolution
                    \.$frameRate
                    \.$gifPlaybackSpeed
                }
            }
            DefaultCase {
                Summary("Convert \(\.$inputFiles) to \(\.$outputFormat)") {
                    \.$resolution
                    \.$quality
                    \.$frameRate
                }
            }
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        let formatChoice = outputFormat
        let formatOption = formatChoice.videoFormatOption
        let dimensions = resolution.dimensions
        let fps = frameRate.fps
        let settings = VideoOutputSettings(
            containerFormat: formatOption,
            videoCodecCandidates: [],
            prefersStreamCopy: !formatOption.usesGIFPalettePipeline && dimensions == nil && fps == nil && (quality == .best || quality == .high),
            useHEVCTag: false,
            resolution: dimensions,
            frameRate: fps,
            gifPlaybackSpeed: formatOption.usesGIFPalettePipeline ? gifPlaybackSpeed.multiplier : nil,
            videoQuality: quality.preset,
            videoBitRateKbps: nil,
            audioCodecCandidates: [],
            audioChannels: nil,
            sampleRate: nil,
            audioBitRateKbps: nil
        )

        #if os(macOS)
        let isMacOS = true
        #else
        let isMacOS = false
        #endif
        let workload: HardwareCapabilitySupport.VideoBatchWorkload
        if formatOption.usesGIFPalettePipeline {
            workload = .gifPalette
        } else if VideoEncoderOption.h264GPU.isCompatible(with: formatOption)
            || VideoEncoderOption.h265GPU.isCompatible(with: formatOption)
            || VideoEncoderOption.proresGPU.isCompatible(with: formatOption) {
            workload = .hardwareEncoded
        } else {
            workload = .multiThreadedCPU
        }
        let maxConcurrency = HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
            isMacOS: isMacOS,
            workload: workload
        )
        let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext()

        let convertedFiles = try await performBatchConversion(
            files: inputFiles,
            progressTitle: String(localized: "Converting Video"),
            prefersGPU: true,
            maxConcurrency: maxConcurrency,
            fallbackInputExtension: "mov",
            outputFileExtension: formatOption.fileExtension,
            outputContentType: formatChoice.contentType
        ) { inputURL, outputURL, onProgress in
            try await VideoConversionEngine.convert(
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: settings,
                inputDurationSeconds: nil,
                ffmpegContext: ffmpegContext,
                onProgress: onProgress
            )
        }

        return .result(value: convertedFiles)
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ConvertVideoIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension ConvertVideoIntent: LongRunningIntent {}

struct ConvertImageIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Convert Image"
    static let description = IntentDescription(
        "Converts one or more image files to PNG, JPEG, WebP, HEIC, AVIF, or GIF using MyConverter, with optional resizing and quality control.",
        categoryName: "Image",
        searchKeywords: ["image", "photo", "convert", "png", "jpeg", "jpg", "webp", "heic", "avif", "gif"],
        resultValueName: "Converted Image Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Image Files",
        description: "One or more image files to convert.",
        supportedContentTypes: [.image, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Format",
        description: "Target output image format (PNG, JPEG, WebP, HEIC, AVIF, or GIF).",
        default: .png
    )
    var outputFormat: ImageOutputFormatChoice

    @Parameter(
        title: "Resolution",
        description: "Target output resolution. Keep Original to preserve dimensions.",
        default: .original
    )
    var resolution: MediaResolutionChoice

    @Parameter(
        title: "Quality",
        description: "Compression quality preset for lossy image formats.",
        default: .best
    )
    var quality: ImageQualityChoice

    @Parameter(
        title: "Preserve Animation",
        description: "Whether to keep all animation frames for animated images.",
        default: true
    )
    var preserveAnimation: Bool

    static var parameterSummary: some ParameterSummary {
        Switch(\.$outputFormat) {
            Case(.png) {
                Summary("Convert \(\.$inputFiles) to \(\.$outputFormat)") {
                    \.$resolution
                }
            }
            Case(.gif) {
                Summary("Convert \(\.$inputFiles) to \(\.$outputFormat)") {
                    \.$resolution
                    \.$preserveAnimation
                }
            }
            Case(.webp) {
                Summary("Convert \(\.$inputFiles) to \(\.$outputFormat)") {
                    \.$resolution
                    \.$quality
                    \.$preserveAnimation
                }
            }
            DefaultCase {
                Summary("Convert \(\.$inputFiles) to \(\.$outputFormat)") {
                    \.$resolution
                    \.$quality
                }
            }
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        let formatChoice = outputFormat
        let formatOption = formatChoice.imageFormatOption
        let dimensions = resolution.dimensions
        let compressionQuality = formatOption.supportsCompressionQuality ? quality.compressionQuality : nil
        let keepAnimation = formatOption.supportsAnimation && preserveAnimation

        #if os(macOS)
        let isMacOS = true
        #else
        let isMacOS = false
        #endif
        let usesAnimatedFFmpeg: Bool
        if !isMacOS && !ImageConversionEngine.canEncodeWithImageIO(formatOption) {
            // In-process FFmpeg-iOS serializes invocations behind a global lock; run 1 worker
            // so FFmpegExecutionBudget gives it all CPU cores instead of throttling to 1 thread.
            usesAnimatedFFmpeg = true
        } else if !keepAnimation {
            usesAnimatedFFmpeg = false
        } else if !ImageConversionEngine.canEncodeWithImageIO(formatOption) {
            usesAnimatedFFmpeg = true
        } else {
            // Static photos targeting GIF encode in parallel via ImageIO; only serialize when
            // every input is multi-frame animated (or unreadable/in-memory with unknown frames).
            // Mixed batches run static ImageIO items across all cores while EmbeddedFFmpegBridge
            // serializes animated items with full multi-core FFmpeg threading.
            usesAnimatedFFmpeg = !inputFiles.isEmpty && inputFiles.allSatisfy { file in
                guard let fileURL = file.fileURL else { return true }
                return SecurityScopedResourceAccess.withAccess(to: fileURL) {
                    let options: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary
                    guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, options) else {
                        return true
                    }
                    let count = CGImageSourceGetCount(source)
                    return ImageConversionEngine.isAnimatedImageSource(source, frameCount: count)
                }
            }
        }
        let maxConcurrency = HardwareCapabilitySupport.recommendedImageBatchConcurrency(
            isMacOS: isMacOS,
            usesAnimatedFFmpeg: usesAnimatedFFmpeg
        )
        let ffmpegContext = ImageConversionEngine.makeFFmpegExecutionContext()

        let convertedFiles = try await performBatchConversion(
            files: inputFiles,
            progressTitle: String(localized: "Converting Image"),
            prefersGPU: true,
            maxConcurrency: maxConcurrency,
            fallbackInputExtension: "png",
            outputFileExtension: formatOption.fileExtension,
            outputContentType: formatChoice.contentType
        ) { inputURL, outputURL, onProgress in
            let capabilities = await ImageConversionEngine.sourceCapabilities(for: inputURL)
            let settings = ImageOutputSettings(
                containerFormat: formatOption,
                resolution: dimensions,
                compressionQuality: compressionQuality,
                pngCompressionLevel: nil,
                preserveAnimation: keepAnimation,
                sourceIsAnimated: capabilities.frameCount > 1,
                sourceHasAlpha: capabilities.hasAlpha
            )

            return try await ImageConversionEngine.convert(
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: settings,
                ffmpegContext: ffmpegContext,
                onProgress: onProgress
            )
        }

        return .result(value: convertedFiles)
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ConvertImageIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension ConvertImageIntent: LongRunningIntent {}

struct ExtractAudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract Audio"
    static let description = IntentDescription(
        "Extracts audio tracks from video files or converts audio files to M4A, MP3, WAV, FLAC, or Opus using MyConverter.",
        categoryName: "Audio",
        searchKeywords: ["audio", "extract", "convert", "mp3", "m4a", "wav", "flac", "opus", "sound"],
        resultValueName: "Converted Audio Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Files",
        description: "One or more audio or video files to extract or convert audio from.",
        supportedContentTypes: [.audio, .movie, .video, .audiovisualContent, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Format",
        description: "Target output audio format (M4A, MP3, WAV, FLAC, or Opus).",
        default: .m4a
    )
    var outputFormat: AudioOutputFormatChoice

    @Parameter(
        title: "Bit Rate",
        description: "Target audio bit rate in Kbps (Auto, or 64 to 320 Kbps) for lossy formats.",
        default: .auto
    )
    var audioBitRate: AudioBitRateChoice

    @Parameter(
        title: "Channels",
        description: "Audio channel mode (Auto, Stereo, or Mono).",
        default: .auto
    )
    var audioChannels: AudioChannelChoice

    static var parameterSummary: some ParameterSummary {
        Switch(\.$outputFormat) {
            Case(.wav) {
                Summary("Extract audio from \(\.$inputFiles) as \(\.$outputFormat)") {
                    \.$audioChannels
                }
            }
            Case(.flac) {
                Summary("Extract audio from \(\.$inputFiles) as \(\.$outputFormat)") {
                    \.$audioChannels
                }
            }
            DefaultCase {
                Summary("Extract audio from \(\.$inputFiles) as \(\.$outputFormat)") {
                    \.$audioBitRate
                    \.$audioChannels
                }
            }
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        let formatChoice = outputFormat
        let formatOption = formatChoice.audioFormatOption
        let isLosslessFormat = formatChoice == .wav || formatChoice == .flac
        let bitRateKbps = isLosslessFormat ? nil : audioBitRate.kbps
        let channelCount = audioChannels.channelCount
        let settings = AudioOutputSettings(
            containerFormat: formatOption,
            audioCodecCandidates: [],
            prefersStreamCopy: bitRateKbps == nil && channelCount == nil,
            audioChannels: channelCount,
            sampleRate: nil,
            audioBitRateKbps: bitRateKbps
        )

        #if os(macOS)
        let isMacOS = true
        let supportsParallelNativeAudio = false
        #else
        let isMacOS = false
        let supportsParallelNativeAudio = VideoConversionEngine.supportsIOSNativeParallelAudioConversion(
            format: formatOption,
            encoder: .auto
        )
        #endif
        let maxConcurrency = HardwareCapabilitySupport.recommendedAudioBatchConcurrency(
            isMacOS: isMacOS,
            supportsParallelNativeAudio: supportsParallelNativeAudio
        )
        let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext()

        let convertedFiles = try await performBatchConversion(
            files: inputFiles,
            progressTitle: String(localized: "Extracting Audio"),
            prefersGPU: false,
            maxConcurrency: maxConcurrency,
            fallbackInputExtension: "m4a",
            outputFileExtension: formatOption.fileExtension,
            outputContentType: formatChoice.contentType
        ) { inputURL, outputURL, onProgress in
            try await VideoConversionEngine.convertAudio(
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: settings,
                inputDurationSeconds: nil,
                ffmpegContext: ffmpegContext,
                onProgress: onProgress
            )
        }

        return .result(value: convertedFiles)
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractAudioIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension ExtractAudioIntent: LongRunningIntent {}

// MARK: - App Shortcuts Provider

nonisolated struct MyConverterShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .blue

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ConvertVideoIntent(),
            phrases: [
                "Convert a video with \(.applicationName)",
                "Convert video in \(.applicationName)",
                "Convert a video to \(\.$outputFormat) with \(.applicationName)"
            ],
            shortTitle: "Convert Video",
            systemImageName: "film"
        )
        AppShortcut(
            intent: ConvertImageIntent(),
            phrases: [
                "Convert an image with \(.applicationName)",
                "Convert image in \(.applicationName)",
                "Convert an image to \(\.$outputFormat) with \(.applicationName)"
            ],
            shortTitle: "Convert Image",
            systemImageName: "photo"
        )
        AppShortcut(
            intent: ExtractAudioIntent(),
            phrases: [
                "Extract audio with \(.applicationName)",
                "Convert audio in \(.applicationName)",
                "Extract \(\.$outputFormat) audio with \(.applicationName)"
            ],
            shortTitle: "Extract Audio",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: SmartConvertMediaIntent(),
            phrases: [
                "Smart convert with \(.applicationName)",
                "Convert media with \(.applicationName)"
            ],
            shortTitle: "Smart Convert",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: ControlCurrentConversionIntent(),
            phrases: [
                "Configure conversion in \(.applicationName)",
                "Convert current files in \(.applicationName)"
            ],
            shortTitle: "Configure Current",
            systemImageName: "slider.horizontal.3"
        )
        AppShortcut(
            intent: StartCurrentConversionIntent(),
            phrases: [
                "Start converting in \(.applicationName)",
                "Start conversion in \(.applicationName)",
                "Convert now in \(.applicationName)"
            ],
            shortTitle: "Start Conversion",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: ControlActiveConversionLifecycleIntent(),
            phrases: [
                "Check conversion status in \(.applicationName)",
                "Control conversion in \(.applicationName)",
                "\(\.$action) in \(.applicationName)"
            ],
            shortTitle: "Conversion Status",
            systemImageName: "gauge.with.dots.needle.33percent"
        )
        AppShortcut(
            intent: CompressVideoToTargetSizeIntent(),
            phrases: [
                "Compress a video with \(.applicationName)",
                "Shrink video size in \(.applicationName)"
            ],
            shortTitle: "Compress Video",
            systemImageName: "arrow.down.right.and.arrow.up.left"
        )
        AppShortcut(
            intent: RunStudioAgentIntent(),
            phrases: [
                "Run Studio in \(.applicationName)",
                "Ask Studio in \(.applicationName)",
                "Process with Studio in \(.applicationName)",
                "Use Studio in \(.applicationName)"
            ],
            shortTitle: "Run Studio AI",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: OpenStudioTabIntent(),
            phrases: [
                "Open Studio in \(.applicationName)",
                "Open \(.applicationName) Studio"
            ],
            shortTitle: "Open Studio",
            systemImageName: "wand.and.sparkles"
        )
    }
}
