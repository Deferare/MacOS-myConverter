enum AudioModeOption: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case stereo = "Stereo"
    case mono = "Mono"

    private static let channelCounts: [Self: Int?] = [
        .auto: nil,
        .stereo: 2,
        .mono: 1
    ]

    var id: String { rawValue }

    var channelCount: Int? { Self.channelCounts[self] ?? nil }
}

enum SampleRateOption: String, CaseIterable, Identifiable, Sendable {
    case original = "Original"
    case hz48000 = "48000 HZ"
    case hz44100 = "44100 HZ"
    case hz32000 = "32000 HZ"
    case hz16000 = "16000 HZ"

    nonisolated var id: String { rawValue }

    nonisolated var hertz: Int? {
        switch self {
        case .original:
            return nil
        case .hz48000:
            return 48_000
        case .hz44100:
            return 44_100
        case .hz32000:
            return 32_000
        case .hz16000:
            return 16_000
        }
    }
}

enum AudioBitRateOption: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case kbps320 = "320 Kbps"
    case kbps256 = "256 Kbps"
    case kbps192 = "192 Kbps"
    case kbps160 = "160 Kbps"
    case kbps128 = "128 Kbps"
    case kbps96 = "96 Kbps"
    case kbps80 = "80 Kbps"
    case kbps64 = "64 Kbps"

    var id: String { rawValue }

    var kbps: Int? {
        optionalParsedLeadingInteger(in: rawValue, isEnabled: self != .auto)
    }
}
