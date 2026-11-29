import Foundation

struct AudioConversionSettings: Equatable {
    var outputFormatID: String = ContentViewModelSettingsDefaults.defaultAudioFormatID
    var audioEncoder: AudioEncoderOption = .auto
    var audioMode: AudioModeOption = .auto
    var sampleRate: SampleRateOption = .original
    var audioBitRate: AudioBitRateOption = .auto
}

struct PersistedAudioConversionSettings: Codable {
    var outputFormat: String
    var audioEncoder: String
    var audioMode: String
    var sampleRate: String
    var audioBitRate: String

    private enum CodingKeys: String, CodingKey {
        case outputFormat
        case audioEncoder
        case audioMode
        case sampleRate
        case audioBitRate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AudioConversionSettings()
        outputFormat = try container.decodeString(forKey: .outputFormat, default: defaults.outputFormatID)
        audioEncoder = try container.decodeString(forKey: .audioEncoder, default: defaults.audioEncoder.rawValue)
        audioMode = try container.decodeString(forKey: .audioMode, default: defaults.audioMode.rawValue)
        sampleRate = try container.decodeString(forKey: .sampleRate, default: defaults.sampleRate.rawValue)
        audioBitRate = try container.decodeString(forKey: .audioBitRate, default: defaults.audioBitRate.rawValue)
    }

    init(from settings: AudioConversionSettings) {
        outputFormat = settings.outputFormatID
        audioEncoder = settings.audioEncoder.rawValue
        audioMode = settings.audioMode.rawValue
        sampleRate = settings.sampleRate.rawValue
        audioBitRate = settings.audioBitRate.rawValue
    }

    var restoredSettings: AudioConversionSettings {
        AudioConversionSettings(
            outputFormatID: outputFormat,
            audioEncoder: restoredOption(audioEncoder, default: .auto),
            audioMode: restoredOption(audioMode, default: .auto),
            sampleRate: restoredOption(sampleRate, default: .original),
            audioBitRate: restoredOption(audioBitRate, default: .auto)
        )
    }
}
