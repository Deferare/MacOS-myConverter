import Foundation

struct VideoConversionSettings: Equatable {
    var outputFormatID: String = ContentViewModelSettingsDefaults.defaultVideoFormatID
    var videoEncoder: VideoEncoderOption = .h264GPU
    var resolution: ResolutionOption = .original
    var frameRate: FrameRateOption = .original
    var gifPlaybackSpeed: GIFPlaybackSpeedOption = .x1_5
    var videoQuality: VideoQualityPreset = .high
    var videoBitRate: VideoBitRateOption = .auto
    var customVideoBitRate: String = "5000"
    var audioEncoder: AudioEncoderOption = .aac
    var audioMode: AudioModeOption = .auto
    var sampleRate: SampleRateOption = .original
    var audioBitRate: AudioBitRateOption = .auto
}

struct PersistedVideoConversionSettings: Codable {
    var outputFormat: String
    var videoEncoder: String
    var resolution: String
    var frameRate: String
    var gifPlaybackSpeed: String
    var videoQuality: String
    var videoBitRate: String
    var customVideoBitRate: String
    var audioEncoder: String
    var audioMode: String
    var sampleRate: String
    var audioBitRate: String

    private enum CodingKeys: String, CodingKey {
        case outputFormat
        case videoEncoder
        case resolution
        case frameRate
        case gifPlaybackSpeed
        case videoQuality
        case videoBitRate
        case customVideoBitRate
        case audioEncoder
        case audioMode
        case sampleRate
        case audioBitRate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = VideoConversionSettings()
        outputFormat = try container.decodeString(forKey: .outputFormat, default: defaults.outputFormatID)
        videoEncoder = try container.decodeString(forKey: .videoEncoder, default: defaults.videoEncoder.rawValue)
        resolution = try container.decodeString(forKey: .resolution, default: defaults.resolution.rawValue)
        frameRate = try container.decodeString(forKey: .frameRate, default: defaults.frameRate.rawValue)
        gifPlaybackSpeed = try container.decodeString(
            forKey: .gifPlaybackSpeed,
            default: defaults.gifPlaybackSpeed.rawValue
        )
        videoQuality = try container.decodeString(forKey: .videoQuality, default: defaults.videoQuality.rawValue)
        videoBitRate = try container.decodeString(forKey: .videoBitRate, default: defaults.videoBitRate.rawValue)
        customVideoBitRate = try container.decodeString(forKey: .customVideoBitRate, default: defaults.customVideoBitRate)
        audioEncoder = try container.decodeString(forKey: .audioEncoder, default: defaults.audioEncoder.rawValue)
        audioMode = try container.decodeString(forKey: .audioMode, default: defaults.audioMode.rawValue)
        sampleRate = try container.decodeString(forKey: .sampleRate, default: defaults.sampleRate.rawValue)
        audioBitRate = try container.decodeString(forKey: .audioBitRate, default: defaults.audioBitRate.rawValue)
    }

    init(from settings: VideoConversionSettings) {
        outputFormat = settings.outputFormatID
        videoEncoder = settings.videoEncoder.rawValue
        resolution = settings.resolution.rawValue
        frameRate = settings.frameRate.rawValue
        gifPlaybackSpeed = settings.gifPlaybackSpeed.rawValue
        videoQuality = settings.videoQuality.rawValue
        videoBitRate = settings.videoBitRate.rawValue
        customVideoBitRate = settings.customVideoBitRate
        audioEncoder = settings.audioEncoder.rawValue
        audioMode = settings.audioMode.rawValue
        sampleRate = settings.sampleRate.rawValue
        audioBitRate = settings.audioBitRate.rawValue
    }

    var restoredSettings: VideoConversionSettings {
        VideoConversionSettings(
            outputFormatID: outputFormat,
            videoEncoder: restoredOption(videoEncoder, default: .h264GPU),
            resolution: restoredOption(resolution, default: .original),
            frameRate: restoredOption(frameRate, default: .original),
            gifPlaybackSpeed: restoredOption(gifPlaybackSpeed, default: .x1_5),
            videoQuality: restoredOption(videoQuality, default: .high),
            videoBitRate: restoredOption(videoBitRate, default: .auto),
            customVideoBitRate: customVideoBitRate,
            audioEncoder: restoredOption(audioEncoder, default: .aac),
            audioMode: restoredOption(audioMode, default: .auto),
            sampleRate: restoredOption(sampleRate, default: .original),
            audioBitRate: restoredOption(audioBitRate, default: .auto)
        )
    }
}
