import Foundation
#if os(iOS)
import UIKit
#endif

extension ContentViewModel.MediaKind {
    func performMediaBatchConversion<OutputSettings: Sendable>(
        in viewModel: ContentViewModel,
        canConvert: Bool,
        missingSourceLog: String,
        fileExtension: String,
        outputLabel: String,
        preferredOutputDestination: OutputDestinationHandle?,
        preferredOutputDirectory: URL?,
        skippedSummaryPrefix: String,
        treatExportCancellationAsCancelled: Bool = false,
        startState: (URL, Bool) -> Void,
        buildOutputSettings: () throws -> OutputSettings,
        prepareBatchEnvironment: @escaping @Sendable (
            [PreparedSourceConversion],
            OutputSettings
        ) async -> ContentViewModel.BatchExecutionEnvironment,
        prepareSingleSourceEnvironment: (
            @MainActor (
                PreparedSourceConversion,
                OutputSettings
            ) async -> ContentViewModel.BatchExecutionEnvironment
        )? = nil,
        validate: @escaping (
            PreparedSourceConversion,
            ContentViewModel.BatchExecutionEnvironment
        ) async -> String?,
        runConversion: @escaping (
            PreparedSourceConversion,
            ContentViewModel.BatchExecutionEnvironment,
            OutputSettings,
            Int,
            Int
        ) async throws -> URL,
        onSavedOutput: @escaping (URL, URL) -> Void,
        onSourceProcessed: @escaping (URL) -> Void,
        onError: (Error) -> Void,
        onSingleSourceCompletion: (() -> Void)? = nil
    ) async {
        let primarySourceURL = sourceURL(in: viewModel)
        guard
            canConvert,
            let sourceSelection = BatchSourceSelectionPlanner.resolve(
                primarySourceURL: primarySourceURL,
                queuedSourceURLs: queuedSourceURLs(in: viewModel),
                completedSourceIDs: Set(convertedOutputURLsBySourceID(in: viewModel).keys),
                sourceIdentifier: { viewModel.sourceIdentifier(for: $0) }
            ),
            let primarySourceURL
        else {
            if primarySourceURL == nil {
                print(missingSourceLog)
            }
            return
        }

        let outputSettings: OutputSettings
        do {
            outputSettings = try buildOutputSettings()
        } catch {
            onError(error)
            return
        }

        guard let resolvedOutputDirectory = await resolveBatchOutputDirectory(
            in: viewModel,
            primarySourceURL: primarySourceURL,
            preferredOutputDestination: preferredOutputDestination,
            preferredOutputDirectory: preferredOutputDirectory,
            outputLabel: outputLabel,
            fileCount: sourceSelection.sourceURLs.count
        ) else {
            return
        }

        let batchContext = await prepareBatchConversionContext(
            sourceURLs: sourceSelection.sourceURLs,
            fileExtension: fileExtension,
            outputDirectory: resolvedOutputDirectory
        )
        guard let batchContext else {
            return
        }

        defer { batchContext.stopAccessingBatchDirectory() }

        do {
            try Task.checkCancellation()
        } catch {
            return
        }

        startState(batchContext.outputDirectoryURL, sourceSelection.shouldResumePartialBatch)

        #if os(macOS)
        let activityToken = ProcessInfo.processInfo.beginActivity(
            options: [
                .userInitiated,
                .idleSystemSleepDisabled,
                .automaticTerminationDisabled,
                .suddenTerminationDisabled
            ],
            reason: "Converting media files"
        )
        defer {
            ProcessInfo.processInfo.endActivity(activityToken)
        }
        #elseif os(iOS)
        var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
        let kind = self
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "MyConverterBatchConversion") { [weak viewModel] in
            Task { @MainActor in
                if let viewModel {
                    kind.cancelConversion(in: viewModel)
                }
                if backgroundTaskID != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundTaskID)
                    backgroundTaskID = .invalid
                }
            }
        }
        defer {
            if backgroundTaskID != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTaskID)
                backgroundTaskID = .invalid
            }
        }
        #endif

        if batchContext.preparedSources.count == 1,
           let preparedSource = batchContext.preparedSources.first,
           let prepareSingleSourceEnvironment {
            defer { onSingleSourceCompletion?() }
            await executeSingleSourceConversion(
                in: viewModel,
                preparedSource: preparedSource,
                outputSettings: outputSettings,
                prepareSingleSourceEnvironment: prepareSingleSourceEnvironment,
                skippedSummaryPrefix: skippedSummaryPrefix,
                treatExportCancellationAsCancelled: treatExportCancellationAsCancelled,
                validate: validate,
                runConversion: runConversion,
                onSavedOutput: onSavedOutput,
                onSourceProcessed: onSourceProcessed,
                onError: onError
            )
            return
        }

        let batchEnvironment = await detachedTaskValue(priority: .userInitiated) {
            await prepareBatchEnvironment(
                batchContext.preparedSources,
                outputSettings
            )
        }
        await executeBatchConversion(
            in: viewModel,
            preparedSources: batchContext.preparedSources,
            batchEnvironment: batchEnvironment,
            skippedSummaryPrefix: skippedSummaryPrefix,
            treatExportCancellationAsCancelled: treatExportCancellationAsCancelled,
            validate: validate,
            runConversion: { preparedSource, environment, index, totalCount in
                try await runConversion(preparedSource, environment, outputSettings, index, totalCount)
            },
            onSavedOutput: onSavedOutput,
            onSourceProcessed: onSourceProcessed,
            onError: onError
        )
    }
}
