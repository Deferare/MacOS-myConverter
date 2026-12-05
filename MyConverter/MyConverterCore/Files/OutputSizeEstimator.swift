import Foundation

nonisolated enum OutputSizeEstimator {
    struct SourceItem: Equatable, Sendable {
        let sizeBytes: Int64?
        let pixelWidth: Int?
        let pixelHeight: Int?
        let durationSeconds: Double?
        let nominalFrameRate: Double?
        let fileExtension: String
        let imageFrameCount: Int?
        let videoCodec: String?
        let videoProResProfile: String?
        let videoBitRateBps: Double?
        let audioCodec: String?
        let audioBitRateBps: Double?
        let audioSampleRateHz: Int?
        let audioChannelCount: Int?
        let audioBitsPerChannel: Int?
        let hasAudioTrack: Bool?
        let audioTrackCount: Int?
        let audioCodecs: [String]?
        let videoIsHDR: Bool?
        let videoIsTenBit: Bool?
        let videoHasAlpha: Bool?
        let audioIsFloatPCM: Bool?
        let attachedPictureBytes: Int64?
        let imageHasAlpha: Bool?
        let imageBitsPerComponent: Int?

        init(
            sizeBytes: Int64? = nil,
            pixelWidth: Int? = nil,
            pixelHeight: Int? = nil,
            durationSeconds: Double? = nil,
            nominalFrameRate: Double? = nil,
            fileExtension: String = "",
            imageFrameCount: Int? = nil,
            videoCodec: String? = nil,
            videoProResProfile: String? = nil,
            videoBitRateBps: Double? = nil,
            audioCodec: String? = nil,
            audioBitRateBps: Double? = nil,
            audioSampleRateHz: Int? = nil,
            audioChannelCount: Int? = nil,
            audioBitsPerChannel: Int? = nil,
            hasAudioTrack: Bool? = nil,
            audioTrackCount: Int? = nil,
            audioCodecs: [String]? = nil,
            videoIsHDR: Bool? = nil,
            videoIsTenBit: Bool? = nil,
            videoHasAlpha: Bool? = nil,
            audioIsFloatPCM: Bool? = nil,
            attachedPictureBytes: Int64? = nil,
            imageHasAlpha: Bool? = nil,
            imageBitsPerComponent: Int? = nil
        ) {
            self.sizeBytes = sizeBytes
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
            self.durationSeconds = durationSeconds
            self.nominalFrameRate = nominalFrameRate
            self.fileExtension = fileExtension.lowercased()
            self.imageFrameCount = imageFrameCount
            self.videoCodec = videoCodec?.lowercased()
            self.videoProResProfile = videoProResProfile?.lowercased()
            self.videoBitRateBps = videoBitRateBps
            self.audioCodec = audioCodec?.lowercased()
            self.audioBitRateBps = audioBitRateBps
            self.audioSampleRateHz = audioSampleRateHz
            self.audioChannelCount = audioChannelCount
            self.audioBitsPerChannel = audioBitsPerChannel
            self.hasAudioTrack = hasAudioTrack
            self.audioTrackCount = audioTrackCount
            self.audioCodecs = audioCodecs?.map { $0.lowercased() }
            self.videoIsHDR = videoIsHDR
            self.videoIsTenBit = videoIsTenBit
            self.videoHasAlpha = videoHasAlpha
            self.audioIsFloatPCM = audioIsFloatPCM
            self.attachedPictureBytes = attachedPictureBytes
            self.imageHasAlpha = imageHasAlpha
            self.imageBitsPerComponent = imageBitsPerComponent
        }
    }

    struct EstimateResult: Equatable, Sendable {
        let estimatedBytes: Int64
        let totalSourceBytes: Int64
        let estimatedItemCount: Int
    }

    enum VideoEncoderKind: Equatable, Sendable {
        case auto
        case h264GPU
        case h264CPU
        case hevcGPU
        case hevcCPU
        case av1CPU
        case vp9CPU
        case vp8CPU
        case mpeg4CPU
        case mpeg2CPU
        case proResGPU
        case proResCPU
        case gif
    }

    enum AudioEncoderKind: Equatable, Sendable {
        case auto
        case aac
        case alac
        case opus
        case vorbis
        case mp3
        case ac3
        case flac
        case pcm
    }

    struct VideoParameters: Equatable, Sendable {
        let outputFileExtension: String
        let videoEncoder: VideoEncoderKind
        let qualityPreset: VideoQualityPreset
        let explicitVideoBitRateKbps: Int?
        let targetMaxWidth: Int?
        let targetMaxHeight: Int?
        let targetFrameRate: Int?
        let gifPlaybackSpeed: Double
        let audioEncoder: AudioEncoderKind
        let audioBitRateKbps: Int?
        let audioSampleRateHz: Int?
        let audioChannelCount: Int?
    }

    struct AudioParameters: Equatable, Sendable {
        let outputFileExtension: String
        let audioEncoder: AudioEncoderKind
        let explicitBitRateKbps: Int?
        let sampleRateHz: Int?
        let channelCount: Int?
    }

    struct ImageParameters: Equatable, Sendable {
        let outputFileExtension: String
        let targetMaxWidth: Int?
        let targetMaxHeight: Int?
        let qualityPercent: Int
        let pngCompressionLevel: Int
        let preserveAnimation: Bool
    }

    enum RowEstimateConfig: Equatable, Sendable {
        case video(VideoParameters)
        case audio(AudioParameters)
        case image(ImageParameters)
    }

    static func estimateSingleFileBytes(
        url: URL,
        metadata: FileRowMetadataLoader.SourceMetadata,
        config: RowEstimateConfig
    ) -> Int64? {
        let source = SourceItem(
            sizeBytes: metadata.sizeBytes,
            pixelWidth: metadata.pixelWidth,
            pixelHeight: metadata.pixelHeight,
            durationSeconds: metadata.durationSeconds,
            nominalFrameRate: metadata.nominalFrameRate,
            fileExtension: url.pathExtension,
            imageFrameCount: metadata.imageFrameCount,
            videoCodec: metadata.videoCodec,
            videoProResProfile: metadata.videoProResProfile,
            videoBitRateBps: metadata.videoBitRateBps,
            audioCodec: metadata.audioCodec,
            audioBitRateBps: metadata.audioBitRateBps,
            audioSampleRateHz: metadata.audioSampleRateHz,
            audioChannelCount: metadata.audioChannelCount,
            audioBitsPerChannel: metadata.audioBitsPerChannel,
            hasAudioTrack: metadata.hasAudioTrack,
            audioTrackCount: metadata.audioTrackCount,
            audioCodecs: metadata.audioCodecs,
            videoIsHDR: metadata.videoIsHDR,
            videoIsTenBit: metadata.videoIsTenBit,
            videoHasAlpha: metadata.videoHasAlpha,
            audioIsFloatPCM: metadata.audioIsFloatPCM,
            attachedPictureBytes: metadata.attachedPictureBytes,
            imageHasAlpha: metadata.imageHasAlpha,
            imageBitsPerComponent: metadata.imageBitsPerComponent
        )
        switch config {
        case let .video(parameters):
            return estimateSingleVideo(source: source, parameters: parameters)
        case let .audio(parameters):
            return estimateSingleAudio(source: source, parameters: parameters)
        case let .image(parameters):
            return estimateSingleImage(source: source, parameters: parameters)
        }
    }

    // MARK: - Video

    // MARK: - Shared Container Helpers

    static func canonicalMuxer(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "mp4", "m4p": return "mp4"
        case "m4v", "m4a", "m4b", "m4r": return "ipod"
        case "mov": return "mov"
        case "mkv", "mka", "mk3d": return "matroska"
        case "webm": return "webm"
        case "ts", "m2ts", "mts", "m2t": return "mpegts"
        case "mpg", "mpeg", "vob": return "mpeg"
        case "flv", "f4v": return "flv"
        case "avi": return "avi"
        case "3gp", "3g2": return "3gp"
        case "ogg", "ogv", "oga": return "ogg"
        case "opus": return "opus"
        case "mp3": return "mp3"
        case "aac", "adts": return "adts"
        case "flac": return "flac"
        case "wav": return "wav"
        case "aif", "aiff": return "aiff"
        case "caf": return "caf"
        case "ac3": return "ac3"
        case "eac3": return "eac3"
        case "gif": return "gif"
        default: return ext.lowercased()
        }
    }

    static func containerOverheadMultiplier(forMuxer muxer: String) -> Double {
        switch muxer {
        case "mpegts": return 1.070
        case "mpeg": return 1.035
        case "avi": return 1.025
        case "flv": return 1.018
        case "ogg": return 1.015
        case "mp4", "mov", "ipod", "3gp": return 1.012
        case "matroska", "webm": return 1.006
        case "caf", "opus": return 1.005
        case "flac", "mp3", "adts": return 1.003
        case "wav", "aiff": return 1.0002
        case "ac3", "eac3": return 1.0015
        default: return 1.010
        }
    }

    static func inferredSourceVideoCodec(forExtension ext: String) -> String? {
        switch ext.lowercased() {
        case "webm": return "vp9"
        case "ogv": return "vp8"
        case "mpg", "mpeg", "vob": return "mpeg2video"
        case "avi", "3gp", "3g2": return "mpeg4"
        case "mp4", "mov", "m4v", "mkv", "flv", "ts", "m2ts", "mts": return "h264"
        default: return nil
        }
    }

    static func isVideoContainerExtension(_ ext: String) -> Bool {
        switch ext.lowercased() {
        case "mp4", "mov", "m4v", "mkv", "webm", "avi", "flv", "3gp", "3g2", "ts", "m2ts", "mts", "mpg", "mpeg", "ogv", "wmv", "asf", "vob", "mxf":
            return true
        default:
            return false
        }
    }

    // MARK: - Safe Arithmetic Helpers

    /// Safely converts a floating-point byte estimate to `Int64`, preventing traps on `NaN`,
    /// `Infinity`, negative values, or `Int64` overflow from corrupt container metadata.
    static func safeEstimatedBytes(_ value: Double, minimum: Int64 = 1_024) -> Int64? {
        guard value.isFinite, value >= 0 else { return nil }
        let maxSafeBytes = Double(Int64.max / 4)
        let clamped = min(value.rounded(), maxSafeBytes)
        return max(minimum, Int64(clamped))
    }

    static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (result, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : result
    }

    // MARK: - Size-Only Fallbacks (MKV/WebM/OGG/Exotic Sources)
}
