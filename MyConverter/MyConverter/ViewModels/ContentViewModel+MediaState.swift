import Foundation

extension ContentViewModel.MediaKind {
    func sourceURL(in viewModel: ContentViewModel) -> URL? {
        viewModel[keyPath: mediaStateDescriptor.sourceURL]
    }

    func setSourceURL(_ url: URL?, in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.sourceURL] = url
    }

    func queuedSourceURLs(in viewModel: ContentViewModel) -> [URL] {
        viewModel[keyPath: mediaStateDescriptor.queuedSourceURLs]
    }

    func setQueuedSourceURLs(_ urls: [URL], in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.queuedSourceURLs] = urls
    }

    func convertedURL(in viewModel: ContentViewModel) -> URL? {
        viewModel[keyPath: mediaStateDescriptor.convertedURL]
    }

    func setConvertedURL(_ url: URL?, in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.convertedURL] = url
    }

    func convertedURLs(in viewModel: ContentViewModel) -> [URL] {
        viewModel[keyPath: mediaStateDescriptor.convertedURLs]
    }

    func setConvertedURLs(_ urls: [URL], in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.convertedURLs] = urls
    }

    func convertedOutputURLsBySourceID(in viewModel: ContentViewModel) -> [String: URL] {
        viewModel[keyPath: mediaStateDescriptor.convertedOutputURLsBySourceID]
    }

    func setConvertedOutputURLsBySourceID(
        _ urlsBySourceID: [String: URL],
        in viewModel: ContentViewModel
    ) {
        viewModel[keyPath: mediaStateDescriptor.convertedOutputURLsBySourceID] = urlsBySourceID
    }

    func convertedOutputSizesBySourceID(in viewModel: ContentViewModel) -> [String: Int64] {
        viewModel[keyPath: mediaStateDescriptor.convertedOutputSizesBySourceID]
    }

    func setConvertedOutputSizesBySourceID(
        _ sizesBySourceID: [String: Int64],
        in viewModel: ContentViewModel
    ) {
        viewModel[keyPath: mediaStateDescriptor.convertedOutputSizesBySourceID] = sizesBySourceID
    }

    func processedSourceIDs(in viewModel: ContentViewModel) -> Set<String> {
        viewModel[keyPath: mediaStateDescriptor.processedSourceIDs]
    }

    func setProcessedSourceIDs(_ sourceIDs: Set<String>, in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.processedSourceIDs] = sourceIDs
    }

    func selectedSourceIDs(in viewModel: ContentViewModel) -> [String] {
        mediaStateSnapshot(in: viewModel).selectedSourceURLs.map(viewModel.sourceIdentifier(for:))
    }

    func hasSelectedSource(in viewModel: ContentViewModel) -> Bool {
        sourceURL(in: viewModel) != nil
    }

    func isAnalyzing(in viewModel: ContentViewModel) -> Bool {
        viewModel[keyPath: mediaStateDescriptor.isAnalyzing]
    }

    func isCheckingPreflight(in viewModel: ContentViewModel) -> Bool {
        viewModel[keyPath: mediaStateDescriptor.isCheckingPreflight]
    }

    func setCheckingPreflight(_ isChecking: Bool, in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.isCheckingPreflight] = isChecking
    }

    func isPreparingConversion(in viewModel: ContentViewModel) -> Bool {
        viewModel[keyPath: mediaStateDescriptor.isPreparingConversion]
    }

    func setPreparingConversion(_ isPreparing: Bool, in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.isPreparingConversion] = isPreparing
    }

    func isConverting(in viewModel: ContentViewModel) -> Bool {
        viewModel[keyPath: mediaStateDescriptor.isConverting]
    }

    func isConversionBusy(in viewModel: ContentViewModel) -> Bool {
        isConverting(in: viewModel) || isPreparingConversion(in: viewModel)
    }

    func compatibilityErrorMessage(in viewModel: ContentViewModel) -> String? {
        viewModel[keyPath: mediaStateDescriptor.compatibilityErrorMessage]
    }

    func compatibilityWarningMessage(in viewModel: ContentViewModel) -> String? {
        viewModel[keyPath: mediaStateDescriptor.compatibilityWarningMessage]
    }

    func setAnalyzing(_ isAnalyzing: Bool, in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.isAnalyzing] = isAnalyzing
    }

    func setAnalysisTask(_ task: Task<Void, Never>?, in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.analysisTask] = task
    }

    func conversionTask(in viewModel: ContentViewModel) -> Task<Void, Never>? {
        viewModel[keyPath: mediaStateDescriptor.conversionTask]
    }

    func setConversionTask(_ task: Task<Void, Never>?, in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.conversionTask] = task
    }

    func cancelAnalysisTask(in viewModel: ContentViewModel) {
        viewModel.cancelTask(at: mediaStateDescriptor.analysisTask)
    }

    func setConverting(_ isConverting: Bool, in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.isConverting] = isConverting
    }

    func setCurrentBatchIndex(_ index: Int, in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.currentBatchIndex] = index
    }

    func currentBatchIndex(in viewModel: ContentViewModel) -> Int {
        viewModel[keyPath: mediaStateDescriptor.currentBatchIndex]
    }

    func setTotalBatchCount(_ count: Int, in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.totalBatchCount] = count
    }

    func totalBatchCount(in viewModel: ContentViewModel) -> Int {
        viewModel[keyPath: mediaStateDescriptor.totalBatchCount]
    }

    func conversionErrorMessage(in viewModel: ContentViewModel) -> String? {
        viewModel[keyPath: mediaStateDescriptor.conversionErrorMessage]
    }

    func setConversionErrorMessage(_ message: String?, in viewModel: ContentViewModel) {
        viewModel[keyPath: mediaStateDescriptor.conversionErrorMessage] = message
    }

    func setCompatibilityMessages(
        warningMessage: String?,
        errorMessage: String?,
        in viewModel: ContentViewModel
    ) {
        viewModel[keyPath: mediaStateDescriptor.compatibilityWarningMessage] = warningMessage
        viewModel[keyPath: mediaStateDescriptor.compatibilityErrorMessage] = errorMessage
    }

    var pendingSelectionAnalysisTaskKeyPath: ReferenceWritableKeyPath<ContentViewModel, Task<Void, Never>?> {
        mediaStateDescriptor.pendingSelectionAnalysisTask
    }
}

// MARK: - MediaStateMutations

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
        outputSizeBytes: Int64? = nil,
        from sourceURL: URL,
        in viewModel: ContentViewModel
    ) {
        let sourceID = viewModel.sourceIdentifier(for: sourceURL)
        switch self {
        case .video:
            viewModel.updateState(\.videoRuntimeState) {
                $0.media.appendConvertedOutput(outputURL, sourceID: sourceID, outputSizeBytes: outputSizeBytes)
            }
        case .image:
            viewModel.updateState(\.imageRuntimeState) {
                $0.media.appendConvertedOutput(outputURL, sourceID: sourceID, outputSizeBytes: outputSizeBytes)
            }
        case .audio:
            viewModel.updateState(\.audioRuntimeState) {
                $0.media.appendConvertedOutput(outputURL, sourceID: sourceID, outputSizeBytes: outputSizeBytes)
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
        let itemProgressByBatchIndex: [Int: Double]
        switch self {
        case .video:
            itemProgressByBatchIndex = viewModel.videoRuntimeState.media.itemProgressByBatchIndex
        case .image:
            itemProgressByBatchIndex = viewModel.imageRuntimeState.media.itemProgressByBatchIndex
        case .audio:
            itemProgressByBatchIndex = viewModel.audioRuntimeState.media.itemProgressByBatchIndex
        }
        return ContentViewModel.MediaStateSnapshot(
            sourceURL: sourceURL(in: viewModel),
            queuedSourceURLs: queuedSourceURLs(in: viewModel),
            convertedURLs: convertedURLs(in: viewModel),
            convertedOutputURLsBySourceID: convertedOutputURLsBySourceID(in: viewModel),
            convertedOutputSizesBySourceID: convertedOutputSizesBySourceID(in: viewModel),
            processedSourceIDs: processedSourceIDs(in: viewModel),
            conversionErrorMessage: conversionErrorMessage(in: viewModel),
            compatibilityWarningMessage: compatibilityWarningMessage(in: viewModel),
            isAnalyzing: isAnalyzing(in: viewModel),
            isCheckingPreflight: isCheckingPreflight(in: viewModel),
            isPreparingConversion: isPreparingConversion(in: viewModel),
            isConverting: isConverting(in: viewModel),
            progress: viewModel[keyPath: mediaStateDescriptor.progress],
            itemProgressByBatchIndex: itemProgressByBatchIndex,
            currentBatchIndex: currentBatchIndex(in: viewModel),
            totalBatchCount: totalBatchCount(in: viewModel)
        )
    }
}

// MARK: - MediaStateSnapshot

extension ContentViewModel {
    struct MediaStateSnapshot {
        let sourceURL: URL?
        let queuedSourceURLs: [URL]
        let convertedURLs: [URL]
        let convertedOutputURLsBySourceID: [String: URL]
        let convertedOutputSizesBySourceID: [String: Int64]
        let processedSourceIDs: Set<String>
        let conversionErrorMessage: String?
        let compatibilityWarningMessage: String?
        let isAnalyzing: Bool
        let isCheckingPreflight: Bool
        let isPreparingConversion: Bool
        let isConverting: Bool
        let progress: Double
        let itemProgressByBatchIndex: [Int: Double]
        let currentBatchIndex: Int
        let totalBatchCount: Int
    }
}

extension ContentViewModel.MediaStateSnapshot {
    var selectedSourceURLs: [URL] {
        guard let sourceURL else { return [] }
        return [sourceURL] + queuedSourceURLs
    }

    var selectedFileCount: Int {
        sourceURL == nil ? 0 : queuedSourceURLs.count + 1
    }

    private static func normalizedDisplayedProgress(_ rawProgress: Double) -> Double {
        let clamped = ContentViewModelSupport.clampedProgress(rawProgress)
        return clamped < 0.01 ? 0 : clamped
    }

    var displayedProgress: Double {
        guard isConverting else { return 0 }
        return Self.normalizedDisplayedProgress(progress)
    }

    var currentBatchItemProgress: Double {
        guard isConverting,
              currentBatchIndex > 0,
              totalBatchCount > 0 else {
            return 0
        }

        if let trackedProgress = itemProgressByBatchIndex[currentBatchIndex - 1] {
            return Self.normalizedDisplayedProgress(trackedProgress)
        }

        let completedBatchCount = Double(currentBatchIndex - 1)
        let totalBatchCount = Double(max(totalBatchCount, 1))
        let itemProgress = (progress * totalBatchCount) - completedBatchCount
        return Self.normalizedDisplayedProgress(itemProgress)
    }
}

// MARK: - MediaStateStatusSupport

extension ContentViewModel.MediaStateSnapshot {
    func conversionStatus(
        validationMessage: String?,
        hintMessage: String? = nil
    ) -> (message: String, level: ContentViewModel.ConversionStatusLevel) {
        if isConverting {
            if totalBatchCount > 1 {
                let current = max(1, currentBatchIndex)
                return (String(localized: "Converting file \(current)/\(totalBatchCount)..."), .normal)
            }
            return (String(localized: "Conversion in progress..."), .normal)
        }

        if isAnalyzing {
            return (String(localized: "Analyzing source compatibility..."), .normal)
        }

        if let validationMessage {
            return (validationMessage, .error)
        }

        if let compatibilityWarningMessage, !compatibilityWarningMessage.isEmpty {
            return (compatibilityWarningMessage, .warning)
        }

        if let hintMessage, !hintMessage.isEmpty {
            return (hintMessage, .warning)
        }

        return (String(localized: "Ready"), .normal)
    }

    var progressText: String {
        let percent = Int((displayedProgress * 100).rounded())
        return "\(max(0, min(percent, 100)))%"
    }

    func canStartConversion(
        validationMessage: String?,
        allowPreparing: Bool = false
    ) -> Bool {
        sourceURL != nil &&
            !isConverting &&
            (allowPreparing || !isPreparingConversion) &&
            !isAnalyzing &&
            !isCheckingPreflight &&
            validationMessage == nil
    }
}

// MARK: - StateProxySupport

extension ContentViewModel {
    func updateState<State: Equatable>(
        _ stateKeyPath: ReferenceWritableKeyPath<ContentViewModel, State>,
        mutate: (inout State) -> Void,
        after updateAction: () -> Void = {}
    ) {
        var state = self[keyPath: stateKeyPath]
        let original = state
        mutate(&state)
        guard state != original else { return }
        self[keyPath: stateKeyPath] = state
        updateAction()
    }

    func updateState<State, Value: Equatable>(
        _ stateKeyPath: ReferenceWritableKeyPath<ContentViewModel, State>,
        value valueKeyPath: WritableKeyPath<State, Value>,
        to newValue: Value,
        after updateAction: () -> Void = {}
    ) {
        var state = self[keyPath: stateKeyPath]
        guard state[keyPath: valueKeyPath] != newValue else { return }
        state[keyPath: valueKeyPath] = newValue
        self[keyPath: stateKeyPath] = state
        updateAction()
    }
}
