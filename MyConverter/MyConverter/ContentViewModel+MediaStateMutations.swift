import Foundation

extension ContentViewModel.MediaKind {
    func prepareConversionStartState(
        in viewModel: ContentViewModel,
        preserveCompletedOutputs: Bool = false
    ) {
        switch self {
        case .video:
            viewModel.updateState(\.videoRuntimeState) {
                $0.media.prepareForConversionStart(preserveCompletedOutputs: preserveCompletedOutputs)
            }
        case .image:
            viewModel.updateState(\.imageRuntimeState) {
                $0.media.prepareForConversionStart(preserveCompletedOutputs: preserveCompletedOutputs)
            }
        case .audio:
            viewModel.updateState(\.audioRuntimeState) {
                $0.media.prepareForConversionStart(preserveCompletedOutputs: preserveCompletedOutputs)
            }
        }
    }

    func appendConvertedOutput(
        _ outputURL: URL,
        from sourceURL: URL,
        in viewModel: ContentViewModel
    ) {
        let sourceID = viewModel.sourceIdentifier(for: sourceURL)
        switch self {
        case .video:
            viewModel.updateState(\.videoRuntimeState) {
                $0.media.appendConvertedOutput(outputURL, sourceID: sourceID)
            }
        case .image:
            viewModel.updateState(\.imageRuntimeState) {
                $0.media.appendConvertedOutput(outputURL, sourceID: sourceID)
            }
        case .audio:
            viewModel.updateState(\.audioRuntimeState) {
                $0.media.appendConvertedOutput(outputURL, sourceID: sourceID)
            }
        }
    }

    func finishConversionState(in viewModel: ContentViewModel) {
        switch self {
        case .video:
            viewModel.updateState(\.videoRuntimeState) { $0.media.finishConversion() }
        case .image:
            viewModel.updateState(\.imageRuntimeState) { $0.media.finishConversion() }
        case .audio:
            viewModel.updateState(\.audioRuntimeState) { $0.media.finishConversion() }
        }
    }

    func markProcessedSource(_ sourceURL: URL, in viewModel: ContentViewModel) {
        var processedSourceIDs = processedSourceIDs(in: viewModel)
        processedSourceIDs.insert(viewModel.sourceIdentifier(for: sourceURL))
        setProcessedSourceIDs(processedSourceIDs, in: viewModel)
    }

    func mediaStateSnapshot(in viewModel: ContentViewModel) -> ContentViewModel.MediaStateSnapshot {
        ContentViewModel.MediaStateSnapshot(
            sourceURL: sourceURL(in: viewModel),
            queuedSourceURLs: queuedSourceURLs(in: viewModel),
            convertedURLs: convertedURLs(in: viewModel),
            convertedOutputURLsBySourceID: convertedOutputURLsBySourceID(in: viewModel),
            processedSourceIDs: processedSourceIDs(in: viewModel),
            conversionErrorMessage: conversionErrorMessage(in: viewModel),
            compatibilityWarningMessage: compatibilityWarningMessage(in: viewModel),
            isAnalyzing: isAnalyzing(in: viewModel),
            isConverting: isConverting(in: viewModel),
            progress: viewModel[keyPath: mediaStateDescriptor.progress],
            currentBatchIndex: currentBatchIndex(in: viewModel),
            totalBatchCount: totalBatchCount(in: viewModel)
        )
    }
}
