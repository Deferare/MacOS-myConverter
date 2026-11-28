import Foundation

extension ContentViewModel {
    func setProgress(_ rawProgress: Double, at keyPath: ReferenceWritableKeyPath<ContentViewModel, Double>) {
        let clamped = clampedProgress(rawProgress)
        let current = self[keyPath: keyPath]
        guard current != clamped else { return }
        self[keyPath: keyPath] = clamped
        PerformanceSignpost.event("ProgressPublish")
    }

    func normalizedBatchProgress(
        itemProgress: Double,
        index: Int,
        totalCount: Int
    ) -> Double {
        let base = Double(index)
        let total = Double(max(totalCount, 1))
        return (base + itemProgress) / total
    }
}

extension ContentViewModel.MediaKind {
    nonisolated
    func batchProgressHandler(
        in viewModel: ContentViewModel,
        index: Int,
        totalCount: Int
    ) -> @Sendable (Double) async -> Void {
        { [weak viewModel] progress in
            guard let viewModel else { return }
            await self.updateBatchProgress(
                in: viewModel,
                itemProgress: progress,
                index: index,
                totalCount: totalCount
            )
        }
    }

    func setProgress(_ rawProgress: Double, in viewModel: ContentViewModel) {
        viewModel.setProgress(rawProgress, at: mediaStateDescriptor.progress)
    }

    func updateBatchProgress(
        in viewModel: ContentViewModel,
        itemProgress: Double,
        index: Int,
        totalCount: Int
    ) {
        guard isConverting(in: viewModel) else { return }
        let clampedItem = viewModel.clampedProgress(itemProgress)
        let aggregatedProgress: Double

        switch self {
        case .video:
            let previous = viewModel.videoRuntimeState.media.itemProgressByBatchIndex[index] ?? 0
            viewModel.videoRuntimeState.media.itemProgressByBatchIndex[index] = max(previous, clampedItem)
            let sum = viewModel.videoRuntimeState.media.itemProgressByBatchIndex.values.reduce(0, +)
            aggregatedProgress = max(
                viewModel.videoRuntimeState.media.conversionProgress,
                sum / Double(max(totalCount, 1))
            )
        case .image:
            let previous = viewModel.imageRuntimeState.media.itemProgressByBatchIndex[index] ?? 0
            viewModel.imageRuntimeState.media.itemProgressByBatchIndex[index] = max(previous, clampedItem)
            let sum = viewModel.imageRuntimeState.media.itemProgressByBatchIndex.values.reduce(0, +)
            aggregatedProgress = max(
                viewModel.imageRuntimeState.media.conversionProgress,
                sum / Double(max(totalCount, 1))
            )
        case .audio:
            let previous = viewModel.audioRuntimeState.media.itemProgressByBatchIndex[index] ?? 0
            viewModel.audioRuntimeState.media.itemProgressByBatchIndex[index] = max(previous, clampedItem)
            let sum = viewModel.audioRuntimeState.media.itemProgressByBatchIndex.values.reduce(0, +)
            aggregatedProgress = max(
                viewModel.audioRuntimeState.media.conversionProgress,
                sum / Double(max(totalCount, 1))
            )
        }

        setProgress(aggregatedProgress, in: viewModel)
    }
}
