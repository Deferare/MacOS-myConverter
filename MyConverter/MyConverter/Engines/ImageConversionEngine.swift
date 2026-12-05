import Foundation
import Synchronization

struct ImageOutputSettings: Sendable {
    let containerFormat: ImageFormatOption
    let resolution: (width: Int, height: Int)?
    let compressionQuality: Double?
    let pngCompressionLevel: Int?
    let preserveAnimation: Bool
    let sourceIsAnimated: Bool
    let sourceHasAlpha: Bool

    nonisolated init(
        containerFormat: ImageFormatOption,
        resolution: (width: Int, height: Int)?,
        compressionQuality: Double?,
        pngCompressionLevel: Int?,
        preserveAnimation: Bool,
        sourceIsAnimated: Bool,
        sourceHasAlpha: Bool = false
    ) {
        self.containerFormat = containerFormat
        self.resolution = resolution
        self.compressionQuality = compressionQuality
        self.pngCompressionLevel = pngCompressionLevel
        self.preserveAnimation = preserveAnimation
        self.sourceIsAnimated = sourceIsAnimated
        self.sourceHasAlpha = sourceHasAlpha
    }
}

struct ImageSourceCapabilities: Sendable {
    let availableOutputFormats: [ImageFormatOption]
    let warningMessage: String?
    let errorMessage: String?
    let frameCount: Int
    let hasAlpha: Bool
}

enum ImageConversionEngine {
    typealias ProgressHandler = @Sendable (Double) async -> Void

    struct IntrospectionCacheState: Sendable {
        var cache: [String: FFmpegIntrospection] = [:]
        var inFlight: [String: InFlightGroupedResult<FFmpegIntrospection>] = [:]
    }

    struct OutputFormatCacheState: Sendable {
        var defaultOutputFormats: [String: [ImageFormatOption]] = [:]
        var imageIODestinationTypes: Set<String>? = nil
        var imageIOAvailableFormats: [ImageFormatOption]? = nil
    }

    struct SourceCapabilityCacheState: Sendable {
        var cache = BoundedKeyedCache<ImageSourceCapabilities>(maxEntries: maxSourceCapabilitiesCacheEntries)
        var inFlight: [String: InFlightContinuation<ImageSourceCapabilities>] = [:]
    }

    nonisolated private static let maxSourceCapabilitiesCacheEntries = 512
    nonisolated static let introspectionCache = Mutex(IntrospectionCacheState())
    nonisolated static let outputFormatCache = Mutex(OutputFormatCacheState())
    nonisolated static let sourceCapabilityCache = Mutex(SourceCapabilityCacheState())

    nonisolated static func storeBoundedCacheValue<Value>(
        _ value: Value,
        forKey key: String,
        in cache: inout BoundedKeyedCache<Value>
    ) {
        cache.insert(value, forKey: key)
    }

    nonisolated static func ffmpegRuntime(
        using runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) -> (any FFmpegRuntime)? {
        runtimeProvider.makeRuntime()
    }

    nonisolated static func isFFmpegAvailable(
        using runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) -> Bool {
        ffmpegRuntime(using: runtimeProvider) != nil
    }
}

enum ImageConversionError: LocalizedError {
    case unreadableImage
    case noFramesFound
    case invalidSourceDimensions
    case unsupportedOutputFormat(ImageFormatOption)
    case ffmpegUnsupportedFormat(ImageFormatOption)
    case ffmpegUnavailableForAnimatedOutput
    case ffmpegFailed(Int32, String)
    case encodingFailed

    private enum Kind: Hashable {
        case unreadableImage
        case noFramesFound
        case invalidSourceDimensions
        case unsupportedOutputFormat
        case ffmpegUnsupportedFormat
        case ffmpegUnavailableForAnimatedOutput
        case ffmpegFailed
        case encodingFailed

        private static let kindMatchers: [(kind: Self, matches: @Sendable (ImageConversionError) -> Bool)] = [
            (.unreadableImage, {
                if case .unreadableImage = $0 { return true }
                return false
            }),
            (.noFramesFound, {
                if case .noFramesFound = $0 { return true }
                return false
            }),
            (.invalidSourceDimensions, {
                if case .invalidSourceDimensions = $0 { return true }
                return false
            }),
            (.unsupportedOutputFormat, {
                if case .unsupportedOutputFormat = $0 { return true }
                return false
            }),
            (.ffmpegUnsupportedFormat, {
                if case .ffmpegUnsupportedFormat = $0 { return true }
                return false
            }),
            (.ffmpegUnavailableForAnimatedOutput, {
                if case .ffmpegUnavailableForAnimatedOutput = $0 { return true }
                return false
            }),
            (.ffmpegFailed, {
                if case .ffmpegFailed = $0 { return true }
                return false
            }),
            (.encodingFailed, {
                if case .encodingFailed = $0 { return true }
                return false
            })
        ]

        static func resolve(from error: ImageConversionError) -> Self {
            Self.kindMatchers.first(where: { $0.matches(error) })?.kind ?? .encodingFailed
        }
    }

    private static let errorMessageProviderByKind: [Kind: @Sendable (Self) -> String] = [
        .unreadableImage: { _ in String(localized: "Failed to read input image file.") },
        .noFramesFound: { _ in String(localized: "No image frame found in source file.") },
        .invalidSourceDimensions: { _ in String(localized: "Input image has invalid dimensions.") },
        .unsupportedOutputFormat: { error in
            guard case let .unsupportedOutputFormat(format) = error else {
                return String(localized: "Image output is not supported in this environment.")
            }
            return String(localized: "\(format.displayName) output is not supported in this environment.")
        },
        .ffmpegUnsupportedFormat: { error in
            guard case let .ffmpegUnsupportedFormat(format) = error else {
                return String(localized: "Image output is not supported by the bundled ffmpeg build.")
            }
            return String(localized: "\(format.displayName) output is not supported by the bundled ffmpeg build.")
        },
        .ffmpegUnavailableForAnimatedOutput: { _ in
            String(localized: "Animated output requires ffmpeg support for this format.")
        },
        .ffmpegFailed: { error in
            guard case let .ffmpegFailed(status, detail) = error else {
                return String(localized: "FFmpeg image conversion failed.")
            }
            if detail.localizedCaseInsensitiveContains("no space left")
                || detail.localizedCaseInsensitiveContains("out of space")
                || detail.localizedCaseInsensitiveContains("enospc") {
                return String(localized: "Not enough storage space to save the converted file.")
            }
            if detail.localizedCaseInsensitiveContains("read-only file system")
                || detail.localizedCaseInsensitiveContains("erofs") {
                return String(localized: "The selected volume or drive is read-only.")
            }
            if detail.localizedCaseInsensitiveContains("input/output error")
                || detail.localizedCaseInsensitiveContains("device not configured")
                || detail.localizedCaseInsensitiveContains("no such device") {
                return String(localized: "The output folder or external drive is no longer available.")
            }
            if detail.localizedCaseInsensitiveContains("operation not permitted")
                || detail.localizedCaseInsensitiveContains("permission denied") {
                return String(localized: "Conversion failed due to file permission issues. Please check input file permissions.")
            }
            let summaryLine = detail
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .last(where: { !$0.isEmpty })
            if let summaryLine {
                return String(localized: "FFmpeg image conversion failed (exit \(status)): \(summaryLine)")
            }
            return String(localized: "FFmpeg image conversion failed (exit \(status)).")
        },
        .encodingFailed: { _ in String(localized: "Failed to encode image with selected settings.") }
    ]

    private var kind: Kind {
        Kind.resolve(from: self)
    }

    private var errorMessage: String {
        Self.errorMessageProviderByKind[kind]?(self) ?? String(localized: "Image conversion failed.")
    }

    var errorDescription: String? { errorMessage }
}
