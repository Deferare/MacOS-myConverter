import Foundation
import SwiftUI

extension ContentViewModel {
    struct VideoFormPresentationState: Equatable {
        let isConverting: Bool
        let settings: VideoEncodingSelectionState

        init(viewModel: ContentViewModel) {
            isConverting = viewModel.videoRuntimeState.media.isConverting
                || viewModel.videoRuntimeState.media.isPreparingConversion
            settings = viewModel.videoEncodingSelectionState
        }
    }

    struct ImageFormPresentationState: Equatable {
        let isConverting: Bool
        let selectedOutputFormat: ImageFormatOption
        let selectedResolution: ResolutionOption
        let selectedQuality: ImageQualityOption
        let selectedPNGCompressionLevel: PNGCompressionLevelOption
        let preserveAnimation: Bool
        let outputFormatOptions: [ImageFormatOption]
        let shouldShowImageQualityOption: Bool
        let shouldShowPNGCompressionOption: Bool
        let shouldShowPreserveAnimationOption: Bool
        let hintMessage: String?

        init(viewModel: ContentViewModel) {
            isConverting = viewModel.imageRuntimeState.media.isConverting
                || viewModel.imageRuntimeState.media.isPreparingConversion
            selectedOutputFormat = viewModel.imageOptionsState.selectedOutputFormat
            selectedResolution = viewModel.imageOptionsState.selectedResolution
            selectedQuality = viewModel.imageOptionsState.selectedQuality
            selectedPNGCompressionLevel = viewModel.imageOptionsState.selectedPNGCompressionLevel
            preserveAnimation = viewModel.imageOptionsState.preserveAnimation
            outputFormatOptions = viewModel.imageOutputFormatOptions
            shouldShowImageQualityOption = viewModel.shouldShowImageQualityOption
            shouldShowPNGCompressionOption = viewModel.shouldShowPNGCompressionOption
            shouldShowPreserveAnimationOption = viewModel.shouldShowPreserveAnimationOption
            hintMessage = ContentViewModel.MediaKind.image.hintMessage(in: viewModel)
        }
    }

    struct AudioFormPresentationState: Equatable {
        let isConverting: Bool
        let selectedOutputFormat: AudioFormatOption
        let audioSettings: AudioEncodingSelectionState
        let outputFormatOptions: [AudioFormatOption]
        let hintMessage: String?

        init(viewModel: ContentViewModel) {
            isConverting = viewModel.audioRuntimeState.media.isConverting
                || viewModel.audioRuntimeState.media.isPreparingConversion
            selectedOutputFormat = viewModel.audioOptionsState.selectedOutputFormat
            audioSettings = viewModel.audioOutputEncodingSelectionState
            outputFormatOptions = viewModel.audioOutputFormatOptions
            hintMessage = ContentViewModel.MediaKind.audio.hintMessage(in: viewModel)
        }
    }

}

// MARK: - ConverterRenderState

extension ContentViewModel {
    struct ConverterScreenState: Equatable {
        let isConverting: Bool
        let canConvert: Bool
        let selectedFileCount: Int
        let selectedFormatLabel: String
        let convertedCount: Int
        let showsSettings: Bool
        let showsResults: Bool
        let destinationHint: String
        let primaryActionTitle: String

        init(
            kind: MediaKind,
            viewModel: ContentViewModel,
            snapshot: MediaStateSnapshot,
            validationMessage: String?
        ) {
            let selectedFileCount = snapshot.selectedFileCount
            let convertedCount = snapshot.convertedURLs.count

            isConverting = snapshot.isConverting
            canConvert = snapshot.canStartConversion(validationMessage: validationMessage)
            self.selectedFileCount = selectedFileCount
            selectedFormatLabel = kind.selectedOutputFormatLabel(in: viewModel)
            self.convertedCount = convertedCount
            showsSettings = selectedFileCount > 0
            showsResults = convertedCount > 0
            destinationHint = kind.selectedOutputDirectoryURL(in: viewModel).map {
                String(localized: "Selected output folder: \(viewModel.abbreviatedOutputDirectoryPath($0))")
            } ?? String(localized: "Select an output folder in Conversion Settings, or choose one after you press Start.")
            primaryActionTitle = snapshot.isConverting ? String(localized: "Cancel") : String(localized: "Start")
        }
    }

    struct ConverterInputHeaderState: Equatable {
        let statusMessage: String
        let statusLevel: ConversionStatusLevel
        let progressText: String
        let isConverting: Bool

        init(
            snapshot: MediaStateSnapshot,
            statusMessage: String,
            statusLevel: ConversionStatusLevel,
            progressText: String
        ) {
            self.statusMessage = statusMessage
            self.statusLevel = statusLevel
            self.progressText = progressText
            isConverting = snapshot.isConverting
        }
    }

    struct ConverterRenderState: Equatable {
        let screenState: ConverterScreenState
        let inputHeaderState: ConverterInputHeaderState
        let selectedFileListState: SelectedFileListState

        init(
            kind: MediaKind,
            viewModel: ContentViewModel,
            snapshot: MediaStateSnapshot,
            validationMessage: String?,
            status: (message: String, level: ConversionStatusLevel)
        ) {
            let selectedFileCount = snapshot.selectedFileCount
            let convertedCount = snapshot.convertedURLs.count
            let resolvedStatus = Self.resolvedStatus(
                selectedFileCount: selectedFileCount,
                convertedCount: convertedCount,
                isConverting: snapshot.isConverting,
                status: status
            )

            screenState = ConverterScreenState(
                kind: kind,
                viewModel: viewModel,
                snapshot: snapshot,
                validationMessage: validationMessage
            )
            inputHeaderState = ConverterInputHeaderState(
                snapshot: snapshot,
                statusMessage: resolvedStatus.message,
                statusLevel: resolvedStatus.level,
                progressText: snapshot.progressText
            )
            selectedFileListState = SelectedFileListState(
                snapshot: snapshot,
                estimateConfig: kind.rowEstimateConfig(in: viewModel)
            )
        }

        private static func resolvedStatus(
            selectedFileCount: Int,
            convertedCount: Int,
            isConverting: Bool,
            status: (message: String, level: ConversionStatusLevel)
        ) -> (message: String, level: ConversionStatusLevel) {
            if selectedFileCount == 0 {
                return (String(localized: "Import files to begin."), .normal)
            }

            if convertedCount > 0 && !isConverting && status.level != .error {
                let message = convertedCount == 1
                    ? String(localized: "Conversion complete.")
                    : String(localized: "\(convertedCount) files converted.")
                return (message, .normal)
            }

            return status
        }
    }
}

extension ContentViewModel.MediaKind {
    func canStartConversion(
        in viewModel: ContentViewModel,
        validationMessage: String?,
        allowPreparing: Bool = false
    ) -> Bool {
        mediaStateSnapshot(in: viewModel).canStartConversion(
            validationMessage: validationMessage,
            allowPreparing: allowPreparing
        )
    }

    func converterRenderState(in viewModel: ContentViewModel) -> ContentViewModel.ConverterRenderState {
        let snapshot = mediaStateSnapshot(in: viewModel)
        let validationMessage = validationMessage(in: viewModel)
        let status = snapshot.conversionStatus(
            validationMessage: validationMessage,
            hintMessage: hintMessage(in: viewModel)
        )

        return ContentViewModel.ConverterRenderState(
            kind: self,
            viewModel: viewModel,
            snapshot: snapshot,
            validationMessage: validationMessage,
            status: status
        )
    }

    func rowEstimateConfig(in viewModel: ContentViewModel) -> OutputSizeEstimator.RowEstimateConfig {
        switch self {
        case .video:
            let options = viewModel.videoOptionsState
            let format = options.selectedOutputFormat
            let ext = format.fileExtension.lowercased()
            let videoEncoder: OutputSizeEstimator.VideoEncoderKind
            if format.usesGIFPalettePipeline || ext == "gif" {
                videoEncoder = .gif
            } else {
                videoEncoder = Self.mapVideoEncoder(options.selectedVideoEncoder)
            }

            let explicitVideoKbps: Int?
            if options.selectedVideoEncoder.supportsVideoBitRate {
                if options.selectedVideoBitRate == .custom {
                    let sanitized = options.customVideoBitRate
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: ",", with: "")
                    explicitVideoKbps = Int(sanitized).flatMap { $0 > 1 ? $0 : nil }
                } else {
                    explicitVideoKbps = options.selectedVideoBitRate.kbps
                }
            } else {
                explicitVideoKbps = nil
            }

            let audioEncoderOption = options.selectedAudioEncoder
            let supportsAudio = format.supportsAudioTrack
            let targetDims = options.selectedResolution.dimensions
            return .video(
                OutputSizeEstimator.VideoParameters(
                    outputFileExtension: ext,
                    videoEncoder: videoEncoder,
                    qualityPreset: options.selectedVideoQuality,
                    explicitVideoBitRateKbps: explicitVideoKbps,
                    targetMaxWidth: targetDims?.width,
                    targetMaxHeight: targetDims?.height,
                    targetFrameRate: options.selectedFrameRate.fps,
                    gifPlaybackSpeed: options.selectedGIFPlaybackSpeed.multiplier,
                    audioEncoder: supportsAudio ? Self.mapAudioEncoder(audioEncoderOption) : .auto,
                    audioBitRateKbps: (supportsAudio && audioEncoderOption.supportsAudioBitRate)
                        ? options.selectedAudioBitRate.kbps
                        : nil,
                    audioSampleRateHz: (supportsAudio && audioEncoderOption.supportsSampleRate)
                        ? options.selectedSampleRate.hertz
                        : nil,
                    audioChannelCount: supportsAudio ? options.selectedAudioMode.channelCount : nil
                )
            )

        case .audio:
            let options = viewModel.audioOptionsState
            let ext = options.selectedOutputFormat.fileExtension.lowercased()
            let encoderOption = options.selectedOutputEncoder
            return .audio(
                OutputSizeEstimator.AudioParameters(
                    outputFileExtension: ext,
                    audioEncoder: Self.mapAudioEncoder(encoderOption),
                    explicitBitRateKbps: encoderOption.supportsAudioBitRate ? options.selectedOutputBitRate.kbps : nil,
                    sampleRateHz: encoderOption.supportsSampleRate ? options.selectedOutputSampleRate.hertz : nil,
                    channelCount: options.selectedOutputMode.channelCount
                )
            )

        case .image:
            let options = viewModel.imageOptionsState
            let format = options.selectedOutputFormat
            let targetDims = options.selectedResolution.dimensions
            return .image(
                OutputSizeEstimator.ImageParameters(
                    outputFileExtension: format.fileExtension.lowercased(),
                    targetMaxWidth: targetDims?.width,
                    targetMaxHeight: targetDims?.height,
                    qualityPercent: options.selectedQuality.percent,
                    pngCompressionLevel: options.selectedPNGCompressionLevel.level,
                    preserveAnimation: options.preserveAnimation && format.supportsAnimation
                )
            )
        }
    }

    private static func mapVideoEncoder(_ option: VideoEncoderOption) -> OutputSizeEstimator.VideoEncoderKind {
        switch option {
        case .auto: return .auto
        case .h264GPU: return .h264GPU
        case .h264CPU: return .h264CPU
        case .h265GPU: return .hevcGPU
        case .h265CPU: return .hevcCPU
        case .av1CPU: return .av1CPU
        case .vp9CPU: return .vp9CPU
        case .vp8CPU: return .vp8CPU
        case .mpeg4CPU: return .mpeg4CPU
        case .mpeg2CPU: return .mpeg2CPU
        case .proresGPU: return .proResGPU
        case .proresCPU: return .proResCPU
        }
    }

    private static func mapAudioEncoder(_ option: AudioEncoderOption) -> OutputSizeEstimator.AudioEncoderKind {
        switch option {
        case .auto: return .auto
        case .aac: return .aac
        case .alac: return .alac
        case .opus: return .opus
        case .vorbis: return .vorbis
        case .mp3: return .mp3
        case .ac3: return .ac3
        case .flac: return .flac
        case .pcm: return .pcm
        }
    }
}

// MARK: - SelectedFileListState

extension ContentViewModel {
    struct SelectedFileListState: Equatable {
        enum RowStatus: Equatable {
            case pending
            case converting(progress: Double)
            case completed(URL, outputSizeBytes: Int64?)
            case skipped
        }

        let selectedURLs: [URL]
        let outputURLsBySourceID: [String: URL]
        let outputSizesBySourceID: [String: Int64]
        let processedSourceIDs: Set<String>
        let isConverting: Bool
        let currentBatchIndex: Int
        let currentItemProgress: Double
        let estimateConfig: OutputSizeEstimator.RowEstimateConfig?
        private let currentConvertingSourceID: String?
        private let convertingProgressBySourceID: [String: Double]

        init(
            selectedURLs: [URL],
            outputURLsBySourceID: [String: URL],
            outputSizesBySourceID: [String: Int64] = [:],
            processedSourceIDs: Set<String>,
            isConverting: Bool,
            currentBatchIndex: Int,
            currentItemProgress: Double,
            itemProgressByBatchIndex: [Int: Double] = [:],
            estimateConfig: OutputSizeEstimator.RowEstimateConfig? = nil
        ) {
            self.selectedURLs = selectedURLs
            self.outputURLsBySourceID = outputURLsBySourceID
            self.outputSizesBySourceID = outputSizesBySourceID
            self.processedSourceIDs = processedSourceIDs
            self.isConverting = isConverting
            self.currentBatchIndex = currentBatchIndex
            self.currentItemProgress = currentItemProgress
            self.estimateConfig = estimateConfig
            let resolved = Self.resolveConvertingProgress(
                selectedURLs: selectedURLs,
                outputURLsBySourceID: outputURLsBySourceID,
                processedSourceIDs: processedSourceIDs,
                isConverting: isConverting,
                currentBatchIndex: currentBatchIndex,
                itemProgressByBatchIndex: itemProgressByBatchIndex
            )
            self.currentConvertingSourceID = resolved.currentSourceID
            self.convertingProgressBySourceID = resolved.progressBySourceID
        }

        func rowStatus(for url: URL) -> RowStatus {
            rowStatus(forSourceID: ContentViewModelSupport.sourceIdentifier(for: url))
        }

        func rowStatus(forSourceID sourceID: String) -> RowStatus {
            if let outputURL = outputURLsBySourceID[sourceID] {
                return .completed(outputURL, outputSizeBytes: outputSizesBySourceID[sourceID])
            }

            if isConverting {
                if let trackedProgress = convertingProgressBySourceID[sourceID] {
                    return .converting(progress: trackedProgress)
                }
                if sourceID == currentConvertingSourceID {
                    return .converting(progress: currentItemProgress)
                }
            }

            if processedSourceIDs.contains(sourceID) {
                return .skipped
            }

            return .pending
        }

        private static func resolveConvertingProgress(
            selectedURLs: [URL],
            outputURLsBySourceID: [String: URL],
            processedSourceIDs: Set<String>,
            isConverting: Bool,
            currentBatchIndex: Int,
            itemProgressByBatchIndex: [Int: Double]
        ) -> (currentSourceID: String?, progressBySourceID: [String: Double]) {
            guard isConverting else {
                return (nil, [:])
            }

            let targetRemainingIndex = currentBatchIndex > 0 ? currentBatchIndex - 1 : -1
            let completedBeforeCurrentRunSourceIDs = Set(outputURLsBySourceID.keys)
                .subtracting(processedSourceIDs)

            var currentSourceID: String?
            var progressBySourceID: [String: Double] = [:]
            var activeIndex = 0
            for sourceURL in selectedURLs {
                let sourceID = ContentViewModelSupport.sourceIdentifier(for: sourceURL)
                guard !completedBeforeCurrentRunSourceIDs.contains(sourceID) else {
                    continue
                }
                if activeIndex == targetRemainingIndex {
                    currentSourceID = sourceID
                }
                if !processedSourceIDs.contains(sourceID),
                   outputURLsBySourceID[sourceID] == nil,
                   let rawProgress = itemProgressByBatchIndex[activeIndex] {
                    let clamped = ContentViewModelSupport.clampedProgress(rawProgress)
                    progressBySourceID[sourceID] = clamped < 0.01 ? 0 : clamped
                }
                activeIndex += 1
            }

            return (currentSourceID, progressBySourceID)
        }

        init(
            snapshot: ContentViewModel.MediaStateSnapshot,
            estimateConfig: OutputSizeEstimator.RowEstimateConfig? = nil
        ) {
            self.init(
                selectedURLs: snapshot.selectedSourceURLs,
                outputURLsBySourceID: snapshot.convertedOutputURLsBySourceID,
                outputSizesBySourceID: snapshot.convertedOutputSizesBySourceID,
                processedSourceIDs: snapshot.processedSourceIDs,
                isConverting: snapshot.isConverting,
                currentBatchIndex: snapshot.currentBatchIndex,
                currentItemProgress: snapshot.currentBatchItemProgress,
                itemProgressByBatchIndex: snapshot.itemProgressByBatchIndex,
                estimateConfig: estimateConfig
            )
        }
    }

    func cancelTask(at keyPath: ReferenceWritableKeyPath<ContentViewModel, Task<Void, Never>?>) {
        self[keyPath: keyPath]?.cancel()
        self[keyPath: keyPath] = nil
    }
}
