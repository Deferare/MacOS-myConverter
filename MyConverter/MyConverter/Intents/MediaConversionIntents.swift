import AppIntents
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - App Intents

struct ConvertVideoIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Convert Video"
    static let description = IntentDescription("Converts one or more video files to another format using MyConverter.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Video Files", supportedContentTypes: [.movie, .video, .audiovisualContent])
    var inputFiles: [IntentFile]

    @Parameter(title: "Format", default: .mp4)
    var outputFormat: VideoOutputFormatChoice

    @Parameter(title: "Resolution", default: .original)
    var resolution: MediaResolutionChoice

    @Parameter(title: "Quality", default: .best)
    var quality: VideoQualityChoice

    @Parameter(title: "Frame Rate", default: .original)
    var frameRate: VideoFrameRateChoice

    @Parameter(title: "GIF Speed", default: .x1_5)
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
    static let description = IntentDescription("Converts one or more image files to another format using MyConverter.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Image Files", supportedContentTypes: [.image])
    var inputFiles: [IntentFile]

    @Parameter(title: "Format", default: .png)
    var outputFormat: ImageOutputFormatChoice

    @Parameter(title: "Resolution", default: .original)
    var resolution: MediaResolutionChoice

    @Parameter(title: "Quality", default: .best)
    var quality: ImageQualityChoice

    @Parameter(title: "Preserve Animation", default: true)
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
    static let description = IntentDescription("Converts or extracts audio from one or more media files using MyConverter.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Media Files", supportedContentTypes: [.audio, .movie, .video, .audiovisualContent])
    var inputFiles: [IntentFile]

    @Parameter(title: "Format", default: .m4a)
    var outputFormat: AudioOutputFormatChoice

    @Parameter(title: "Bit Rate", default: .auto)
    var audioBitRate: AudioBitRateChoice

    @Parameter(title: "Channels", default: .auto)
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
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ConvertVideoIntent(),
            phrases: [
                "Convert a video with \(.applicationName)",
                "Convert video in \(.applicationName)"
            ],
            shortTitle: "Convert Video",
            systemImageName: "film"
        )
        AppShortcut(
            intent: ConvertImageIntent(),
            phrases: [
                "Convert an image with \(.applicationName)",
                "Convert image in \(.applicationName)"
            ],
            shortTitle: "Convert Image",
            systemImageName: "photo"
        )
        AppShortcut(
            intent: ExtractAudioIntent(),
            phrases: [
                "Extract audio with \(.applicationName)",
                "Convert audio in \(.applicationName)"
            ],
            shortTitle: "Extract Audio",
            systemImageName: "waveform"
        )
    }
}
