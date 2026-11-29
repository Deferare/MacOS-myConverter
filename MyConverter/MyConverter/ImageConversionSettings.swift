import Foundation

struct ImageConversionSettings: Equatable {
    var outputFormatID: String = "public.png"
    var resolution: ResolutionOption = .original
    var quality: ImageQualityOption = .best
    var pngCompressionLevel: PNGCompressionLevelOption = .balanced
    var preserveAnimation: Bool = true
}

struct PersistedImageConversionSettings: Codable {
    var outputFormat: String
    var resolution: String
    var quality: String
    var pngCompressionLevel: String
    var preserveAnimation: Bool

    private enum CodingKeys: String, CodingKey {
        case outputFormat
        case resolution
        case quality
        case pngCompressionLevel
        case preserveAnimation
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ImageConversionSettings()
        outputFormat = try container.decodeString(forKey: .outputFormat, default: defaults.outputFormatID)
        resolution = try container.decodeString(forKey: .resolution, default: defaults.resolution.rawValue)
        quality = try container.decodeString(forKey: .quality, default: defaults.quality.rawValue)
        pngCompressionLevel = try container.decodeString(
            forKey: .pngCompressionLevel,
            default: defaults.pngCompressionLevel.rawValue
        )
        preserveAnimation = try container.decodeBool(forKey: .preserveAnimation, default: defaults.preserveAnimation)
    }

    init(from settings: ImageConversionSettings) {
        outputFormat = settings.outputFormatID
        resolution = settings.resolution.rawValue
        quality = settings.quality.rawValue
        pngCompressionLevel = settings.pngCompressionLevel.rawValue
        preserveAnimation = settings.preserveAnimation
    }

    var restoredSettings: ImageConversionSettings {
        ImageConversionSettings(
            outputFormatID: outputFormat,
            resolution: restoredOption(resolution, default: .original),
            quality: restoredOption(quality, default: .best),
            pngCompressionLevel: restoredOption(pngCompressionLevel, default: .balanced),
            preserveAnimation: preserveAnimation
        )
    }
}
