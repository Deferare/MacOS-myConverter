import Foundation

struct VideoOutputSettings: Sendable {
    let containerFormat: VideoFormatOption
    let videoCodecCandidates: [String]
    let prefersStreamCopy: Bool
    let useHEVCTag: Bool
    let resolution: (width: Int, height: Int)?
    let frameRate: Int?
    let gifPlaybackSpeed: Double?
    let videoQuality: VideoQualityPreset
    let videoBitRateKbps: Int?
    let audioCodecCandidates: [String]
    let audioChannels: Int?
    let sampleRate: Int?
    let audioBitRateKbps: Int?

    nonisolated init(
        containerFormat: VideoFormatOption,
        videoCodecCandidates: [String],
        prefersStreamCopy: Bool = false,
        useHEVCTag: Bool,
        resolution: (width: Int, height: Int)?,
        frameRate: Int?,
        gifPlaybackSpeed: Double?,
        videoQuality: VideoQualityPreset = .high,
        videoBitRateKbps: Int?,
        audioCodecCandidates: [String],
        audioChannels: Int?,
        sampleRate: Int?,
        audioBitRateKbps: Int?
    ) {
        self.containerFormat = containerFormat
        self.videoCodecCandidates = videoCodecCandidates
        self.prefersStreamCopy = prefersStreamCopy
        self.useHEVCTag = useHEVCTag
        self.resolution = resolution
        self.frameRate = frameRate
        self.gifPlaybackSpeed = gifPlaybackSpeed
        self.videoQuality = videoQuality
        self.videoBitRateKbps = videoBitRateKbps
        self.audioCodecCandidates = audioCodecCandidates
        self.audioChannels = audioChannels
        self.sampleRate = sampleRate
        self.audioBitRateKbps = audioBitRateKbps
    }
}

struct VideoSourceCapabilities: Sendable {
    let availableOutputFormats: [VideoFormatOption]
    let warningMessage: String?
    let errorMessage: String?
}

struct AudioOutputSettings: Sendable {
    let containerFormat: AudioFormatOption
    let audioCodecCandidates: [String]
    let prefersStreamCopy: Bool
    let audioChannels: Int?
    let sampleRate: Int?
    let audioBitRateKbps: Int?

    nonisolated init(
        containerFormat: AudioFormatOption,
        audioCodecCandidates: [String],
        prefersStreamCopy: Bool = false,
        audioChannels: Int?,
        sampleRate: Int?,
        audioBitRateKbps: Int?
    ) {
        self.containerFormat = containerFormat
        self.audioCodecCandidates = audioCodecCandidates
        self.prefersStreamCopy = prefersStreamCopy
        self.audioChannels = audioChannels
        self.sampleRate = sampleRate
        self.audioBitRateKbps = audioBitRateKbps
    }
}

struct AudioSourceCapabilities: Sendable {
    let availableOutputFormats: [AudioFormatOption]
    let warningMessage: String?
    let errorMessage: String?
}
