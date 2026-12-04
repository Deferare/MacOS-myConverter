import AVFoundation
import Foundation

enum ConversionError: LocalizedError {
    case unsupportedSource
    case drmProtected
    case unreadableAsset
    case noTracksFound
    case noVideoTrackFound
    case invalidCustomVideoBitRate(String)
    case noCompatiblePreset([String])
    case cannotCreateExportSession(String)
    case unsupportedOutputType(VideoFormatOption)
    case exportCancelled
    case exportFailed(underlying: Error?, preset: String)
    case ffmpegUnavailable
    case ffmpegFailed(Int32, String)
    case outputSaveFailed(String, String)
}

// MARK: - ErrorKind

nonisolated struct ConversionErrorMetadata: Sendable {
    let errorDescription: String
    let debugInfo: String
}

nonisolated enum ConversionErrorKind: Hashable, Sendable {
    case unsupportedSource
    case drmProtected
    case unreadableAsset
    case noTracksFound
    case noVideoTrackFound
    case invalidCustomVideoBitRate
    case noCompatiblePreset
    case cannotCreateExportSession
    case unsupportedOutputType
    case exportCancelled
    case exportFailed
    case ffmpegUnavailable
    case ffmpegFailed
    case outputSaveFailed

    private static let kindMatchers: [(kind: Self, matches: @Sendable (ConversionError) -> Bool)] = [
        (.unsupportedSource, {
            if case .unsupportedSource = $0 { return true }
            return false
        }),
        (.drmProtected, {
            if case .drmProtected = $0 { return true }
            return false
        }),
        (.unreadableAsset, {
            if case .unreadableAsset = $0 { return true }
            return false
        }),
        (.noTracksFound, {
            if case .noTracksFound = $0 { return true }
            return false
        }),
        (.noVideoTrackFound, {
            if case .noVideoTrackFound = $0 { return true }
            return false
        }),
        (.invalidCustomVideoBitRate, {
            if case .invalidCustomVideoBitRate = $0 { return true }
            return false
        }),
        (.noCompatiblePreset, {
            if case .noCompatiblePreset = $0 { return true }
            return false
        }),
        (.cannotCreateExportSession, {
            if case .cannotCreateExportSession = $0 { return true }
            return false
        }),
        (.unsupportedOutputType, {
            if case .unsupportedOutputType = $0 { return true }
            return false
        }),
        (.exportCancelled, {
            if case .exportCancelled = $0 { return true }
            return false
        }),
        (.exportFailed, {
            if case .exportFailed = $0 { return true }
            return false
        }),
        (.ffmpegUnavailable, {
            if case .ffmpegUnavailable = $0 { return true }
            return false
        }),
        (.ffmpegFailed, {
            if case .ffmpegFailed = $0 { return true }
            return false
        }),
        (.outputSaveFailed, {
            if case .outputSaveFailed = $0 { return true }
            return false
        })
    ]

    static func resolve(from error: ConversionError) -> Self {
        Self.kindMatchers.first(where: { $0.matches(error) })?.kind ?? .unsupportedSource
    }
}

extension ConversionError {
    var kind: ConversionErrorKind {
        ConversionErrorKind.resolve(from: self)
    }
}

// MARK: - ErrorMetadata

nonisolated enum ConversionErrorMetadataProvider {
    static func metadata(for error: ConversionError, kind: ConversionErrorKind) -> ConversionErrorMetadata {
        switch kind {
        case .unsupportedSource:
            return ConversionErrorMetadata(
                errorDescription: String(localized: "Failed to read input files."),
                debugInfo: "Unsupported codec/container for this source."
            )
        case .drmProtected:
            return ConversionErrorMetadata(
                errorDescription: String(localized: "This file is DRM-protected and cannot be converted."),
                debugInfo: "AVAsset.hasProtectedContent is true."
            )
        case .unreadableAsset:
            return ConversionErrorMetadata(
                errorDescription: String(localized: "Could not parse input video file."),
                debugInfo: "Input file parser failed (codec/container might be unsupported)."
            )
        case .noTracksFound:
            return ConversionErrorMetadata(
                errorDescription: String(localized: "No video/audio tracks found."),
                debugInfo: "Video/Audio track not detected."
            )
        case .noVideoTrackFound:
            return ConversionErrorMetadata(
                errorDescription: String(localized: "No video track found."),
                debugInfo: "Video track not detected."
            )
        case .invalidCustomVideoBitRate:
            guard case let .invalidCustomVideoBitRate(value) = error else {
                return ConversionErrorMetadata(
                    errorDescription: String(localized: "Custom Video Bit Rate must be an integer greater than 1 (Kbps)."),
                    debugInfo: "Input value unavailable."
                )
            }
            return ConversionErrorMetadata(
                errorDescription: String(localized: "Custom Video Bit Rate must be an integer greater than 1 (Kbps)."),
                debugInfo: "Input value: \(value)"
            )
        case .noCompatiblePreset:
            guard case let .noCompatiblePreset(presets) = error else {
                return ConversionErrorMetadata(
                    errorDescription: String(localized: "No compatible export preset found in AVFoundation."),
                    debugInfo: "Supported presets unavailable."
                )
            }
            return ConversionErrorMetadata(
                errorDescription: String(localized: "No compatible export preset found in AVFoundation."),
                debugInfo: "Supported presets: \(presets.joined(separator: ", "))"
            )
        case .cannotCreateExportSession:
            guard case let .cannotCreateExportSession(preset) = error else {
                return ConversionErrorMetadata(
                    errorDescription: String(localized: "Could not create conversion session."),
                    debugInfo: "Preset unavailable."
                )
            }
            return ConversionErrorMetadata(
                errorDescription: String(localized: "Could not create conversion session."),
                debugInfo: "Failed to create session with preset: \(preset)"
            )
        case .unsupportedOutputType:
            guard case let .unsupportedOutputType(format) = error else {
                return ConversionErrorMetadata(
                    errorDescription: String(localized: "Output is not supported on this device."),
                    debugInfo: "Output file type unavailable."
                )
            }
            return ConversionErrorMetadata(
                errorDescription: String(localized: "\(format.displayName) output is not supported on this device."),
                debugInfo: "Does not allow .\(format.fileExtension) as outputFileType."
            )
        case .exportCancelled:
            return ConversionErrorMetadata(
                errorDescription: String(localized: "Conversion cancelled."),
                debugInfo: "Status: cancelled"
            )
        case .exportFailed:
            guard case let .exportFailed(underlying, preset) = error else {
                return ConversionErrorMetadata(
                    errorDescription: String(localized: "AVAssetExportSession conversion failed."),
                    debugInfo: "Preset unavailable."
                )
            }
            if let underlying {
                return ConversionErrorMetadata(
                    errorDescription: exportFailureDescription(for: underlying),
                    debugInfo: "Preset: \(preset), Detail: \(underlying.localizedDescription)"
                )
            }
            return ConversionErrorMetadata(
                errorDescription: String(localized: "AVAssetExportSession conversion failed."),
                debugInfo: "Preset: \(preset)"
            )
        case .ffmpegUnavailable:
            return ConversionErrorMetadata(
                errorDescription: String(localized: "AVFoundation cannot open this source and ffmpeg was not found."),
                debugInfo: "brew install ffmpeg or include ffmpeg in app bundle."
            )
        case .ffmpegFailed:
            guard case let .ffmpegFailed(code, output) = error else {
                return ConversionErrorMetadata(
                    errorDescription: String(localized: "FFmpeg conversion failed."),
                    debugInfo: "FFmpeg error details unavailable."
                )
            }

            let errorDescription: String
            if output.localizedCaseInsensitiveContains("no space left")
                || output.localizedCaseInsensitiveContains("out of space")
                || output.localizedCaseInsensitiveContains("enospc") {
                errorDescription = String(localized: "Not enough storage space to save the converted file.")
            } else if output.localizedCaseInsensitiveContains("read-only file system")
                || output.localizedCaseInsensitiveContains("erofs") {
                errorDescription = String(localized: "The selected volume or drive is read-only.")
            } else if output.localizedCaseInsensitiveContains("input/output error")
                || output.localizedCaseInsensitiveContains("device not configured")
                || output.localizedCaseInsensitiveContains("no such device") {
                errorDescription = String(localized: "The output folder or external drive is no longer available.")
            } else if output.localizedCaseInsensitiveContains("operation not permitted") ||
                output.localizedCaseInsensitiveContains("permission denied") {
                errorDescription = String(localized: "Conversion failed due to file permission issues. Please check input file permissions.")
            } else if output.localizedCaseInsensitiveContains("hardware accelerated av1 decoding") {
                errorDescription = String(localized: "This device cannot decode this AV1 video (unsupported hardware decoder or resolution).")
            } else if output.localizedCaseInsensitiveContains("moov atom not found")
                || output.localizedCaseInsensitiveContains("invalid data found")
                || output.localizedCaseInsensitiveContains("could not find codec parameters") {
                errorDescription = String(localized: "This file format or codec is corrupted or not supported on this device.")
            } else if output.localizedCaseInsensitiveContains("matches no streams")
                || output.localizedCaseInsensitiveContains("does not contain any stream") {
                errorDescription = String(localized: "This file does not contain an audio track to extract.")
            } else if output.localizedCaseInsensitiveContains("unknown encoder") ||
                output.localizedCaseInsensitiveContains("encoder not found") {
                errorDescription = String(localized: "Selected output format is not supported by the bundled ffmpeg encoders.")
            } else {
                errorDescription = String(localized: "FFmpeg conversion failed.")
            }

            return ConversionErrorMetadata(
                errorDescription: errorDescription,
                debugInfo: "FFmpeg exit code: \(code). Detail: \(output)"
            )
        case .outputSaveFailed:
            guard case let .outputSaveFailed(path, reason) = error else {
                return ConversionErrorMetadata(
                    errorDescription: String(localized: "Failed to save output file. Please check app storage permissions."),
                    debugInfo: "Save path unavailable."
                )
            }
            let description: String
            if reason.localizedCaseInsensitiveContains("no space left")
                || reason.localizedCaseInsensitiveContains("out of space")
                || reason.localizedCaseInsensitiveContains("ENOSPC") {
                description = String(localized: "Not enough storage space to save the converted file.")
            } else if reason.localizedCaseInsensitiveContains("read-only")
                || reason.localizedCaseInsensitiveContains("EROFS") {
                description = String(localized: "The selected volume or drive is read-only.")
            } else if reason.localizedCaseInsensitiveContains("no such file")
                || reason.localizedCaseInsensitiveContains("not configured")
                || reason.localizedCaseInsensitiveContains("no such device")
                || reason.localizedCaseInsensitiveContains("input/output error")
                || reason.localizedCaseInsensitiveContains("volume") {
                description = String(localized: "The output folder or external drive is no longer available.")
            } else {
                description = String(localized: "Failed to save output file. Please check app storage permissions.")
            }
            return ConversionErrorMetadata(
                errorDescription: description,
                debugInfo: "Save path: \(path), Detail: \(reason)"
            )
        }
    }

    private static func exportFailureDescription(for underlying: Error) -> String {
        var current: NSError? = underlying as NSError
        var remainingDepth = 8

        while let nsError = current, remainingDepth > 0 {
            remainingDepth -= 1
            let message = nsError.localizedDescription
            if (nsError.domain == NSCocoaErrorDomain && nsError.code == CocoaError.fileWriteOutOfSpace.rawValue)
                || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(POSIXErrorCode.ENOSPC.rawValue))
                || message.localizedCaseInsensitiveContains("no space left")
                || message.localizedCaseInsensitiveContains("out of space")
                || message.localizedCaseInsensitiveContains("ENOSPC") {
                return String(localized: "Not enough storage space to save the converted file.")
            }

            if (nsError.domain == NSCocoaErrorDomain && nsError.code == CocoaError.fileWriteVolumeReadOnly.rawValue)
                || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(POSIXErrorCode.EROFS.rawValue))
                || message.localizedCaseInsensitiveContains("read-only file system") {
                return String(localized: "The selected volume or drive is read-only.")
            }

            if (nsError.domain == NSCocoaErrorDomain && (
                nsError.code == CocoaError.fileWriteNoPermission.rawValue
                || nsError.code == CocoaError.fileReadNoPermission.rawValue
            ))
                || (nsError.domain == NSPOSIXErrorDomain && (
                    nsError.code == Int(POSIXErrorCode.EACCES.rawValue)
                    || nsError.code == Int(POSIXErrorCode.EPERM.rawValue)
                ))
                || message.localizedCaseInsensitiveContains("operation not permitted")
                || message.localizedCaseInsensitiveContains("permission denied") {
                return String(localized: "Conversion failed due to file permission issues. Please check input file permissions.")
            }

            if (nsError.domain == NSCocoaErrorDomain && (
                nsError.code == CocoaError.fileNoSuchFile.rawValue
                || nsError.code == CocoaError.fileReadNoSuchFile.rawValue
            ))
                || (nsError.domain == NSPOSIXErrorDomain && (
                    nsError.code == Int(POSIXErrorCode.ENOENT.rawValue)
                    || nsError.code == Int(POSIXErrorCode.EIO.rawValue)
                    || nsError.code == Int(POSIXErrorCode.ENXIO.rawValue)
                    || nsError.code == Int(POSIXErrorCode.ENODEV.rawValue)
                )) {
                return String(localized: "The output folder or external drive is no longer available.")
            }

            if nsError.domain == AVFoundationErrorDomain {
                switch nsError.code {
                case AVError.Code.contentIsProtected.rawValue,
                     AVError.Code.contentIsNotAuthorized.rawValue,
                     AVError.Code.applicationIsNotAuthorized.rawValue:
                    return String(localized: "This file is DRM-protected and cannot be converted.")
                case AVError.Code.fileFormatNotRecognized.rawValue,
                     AVError.Code.fileFailedToParse.rawValue,
                     AVError.Code.formatUnsupported.rawValue,
                     AVError.Code.decoderNotFound.rawValue:
                    return String(localized: "This file format or codec is corrupted or not supported on this device.")
                case -11819: // AVError.Code.mediaServicesWereReset (iOS/iPadOS)
                    return String(localized: "Media services were interrupted due to high system load. Please try again or lower the output resolution.")
                default:
                    break
                }
            }

            if nsError.domain == NSOSStatusErrorDomain {
                switch nsError.code {
                case -12900, -12902, -12908, -12911:
                    return String(localized: "Hardware video encoding is not supported for these settings on this device. Try a different codec or lower resolution.")
                default:
                    break
                }
            }

            current = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        }

        return String(localized: "AVAssetExportSession conversion failed.")
    }
}

extension ConversionError {
    var metadata: ConversionErrorMetadata {
        ConversionErrorMetadataProvider.metadata(for: self, kind: kind)
    }

    var errorDescription: String? { metadata.errorDescription }

    var debugInfo: String { metadata.debugInfo }
}
