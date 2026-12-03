import AppIntents
#if os(iOS)
import BackgroundTasks
#endif
import Foundation
import Synchronization
import UniformTypeIdentifiers

// MARK: - Intent File & Batch Runtime Support

private nonisolated final class IntentCancellationBridge: Sendable {
    private struct State: Sendable {
        var isCancelled = false
        var cancelAction: (@Sendable () -> Void)?
    }

    private let state = Mutex(State())

    func setCancelAction(_ action: @escaping @Sendable () -> Void) {
        let shouldInvokeImmediately = state.withLock { current -> Bool in
            if current.isCancelled {
                current.cancelAction = nil
                return true
            }
            current.cancelAction = action
            return false
        }
        if shouldInvokeImmediately {
            action()
        }
    }

    func cancel() {
        let action = state.withLock { current -> (@Sendable () -> Void)? in
            current.isCancelled = true
            let existing = current.cancelAction
            current.cancelAction = nil
            return existing
        }
        action?()
    }
}

private nonisolated final class IntentProgressTracker: Sendable {
    private struct State: Sendable {
        var progresses: [Double]
        var lastUnits: Int64 = -1
    }

    private let progress: Progress
    private let totalFiles: Int
    private let state: Mutex<State>

    init(progress: Progress, totalFiles: Int, title: String) {
        self.progress = progress
        self.totalFiles = max(1, totalFiles)
        self.state = Mutex(State(progresses: Array(repeating: 0.0, count: self.totalFiles)))
        progress.totalUnitCount = Int64(self.totalFiles) * 1000
        progress.completedUnitCount = 0
        progress.localizedDescription = title
        progress.localizedAdditionalDescription = ""
    }

    func update(fileIndex: Int, filename: String, fileProgress: Double) {
        guard fileProgress.isFinite else { return }
        let clamped = min(max(fileProgress, 0.0), 1.0)
        state.withLock { current in
            guard fileIndex >= 0 && fileIndex < current.progresses.count else {
                return
            }
            if clamped > current.progresses[fileIndex] {
                current.progresses[fileIndex] = clamped
            }
            let totalProgress = current.progresses.reduce(0.0, +)
            let units = min(progress.totalUnitCount, Int64((totalProgress * 1000.0).rounded()))
            guard units > current.lastUnits || current.lastUnits < 0 else {
                return
            }
            current.lastUnits = units
            let percent = Int(((totalProgress / Double(totalFiles)) * 100.0).rounded())
            let completedCount = current.progresses.filter { $0 >= 0.999 }.count
            let description = totalFiles > 1
                ? "\(min(completedCount + 1, totalFiles))/\(totalFiles) · \(filename) (\(percent)%)"
                : "\(filename) (\(percent)%)"
            progress.completedUnitCount = units
            progress.localizedAdditionalDescription = description
        }
    }

    func finish() {
        state.withLock { current in
            current.lastUnits = progress.totalUnitCount
            progress.completedUnitCount = progress.totalUnitCount
        }
    }
}

private nonisolated final class IntentCreatedOutputCollector: Sendable {
    private let urls = Mutex<[URL]>([])

    func append(_ url: URL) {
        urls.withLock { $0.append(url) }
    }

    func removeAll() {
        let targets = urls.withLock { current -> [URL] in
            let snapshot = current
            current.removeAll()
            return snapshot
        }
        for url in targets {
            try? OutputPathUtilities.removeFileIfExists(at: url)
        }
    }
}

private nonisolated enum MediaIntentFileSupport {
    private static func filenameStem(of filename: String) -> String {
        URL(filePath: filename, directoryHint: .notDirectory)
            .deletingPathExtension()
            .lastPathComponent
    }

    private static func filenameExtension(of filename: String) -> String {
        URL(filePath: filename, directoryHint: .notDirectory)
            .pathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func materializeInputURL(
        from intentFile: IntentFile,
        fallbackExtension: String
    ) throws -> (url: URL, ownsTemporaryFile: Bool) {
        if let fileURL = intentFile.fileURL {
            return (fileURL, false)
        }

        let baseName = OutputPathUtilities.normalizedGeneratedBaseName(
            filenameStem(of: intentFile.filename),
            fallback: "input"
        )
        let candidateExt = filenameExtension(of: intentFile.filename)
        let ext = candidateExt.isEmpty
            ? (intentFile.type?.preferredFilenameExtension ?? fallbackExtension)
            : candidateExt
        let filename = OutputPathUtilities.generatedFilenameComponent(
            baseName: baseName,
            fileExtension: ext,
            suffix: "_intent_\(UUID().uuidString)"
        )
        let tempURL = OutputPathUtilities.workingDirectoryURL()
            .appending(path: filename, directoryHint: .notDirectory)
        try intentFile.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    static var intentOutputsDirectoryURL: URL {
        URL.temporaryDirectory
            .appending(path: "IntentOutputs", directoryHint: .isDirectory)
    }

    static func cleanupOrphanedIntentOutputs(
        olderThan maxAge: TimeInterval = 60 * 60 * 2,
        now: Date = Date()
    ) {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: intentOutputsDirectoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for entry in entries {
            let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let timestamp = values?.contentModificationDate ?? values?.creationDate ?? .distantPast
            if now.timeIntervalSince(timestamp) >= maxAge {
                try? fileManager.removeItem(at: entry)
            }
        }
    }

    static func makeIntentOutputURL(
        sourceFilename: String,
        fileExtension: String
    ) throws -> URL {
        let outputDirectory = intentOutputsDirectoryURL
        try FileManager.default.createDirectory(
            at: outputDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )
        let stem = OutputPathUtilities.normalizedGeneratedBaseName(
            filenameStem(of: sourceFilename),
            fallback: "converted"
        )
        let filename = OutputPathUtilities.generatedFilenameComponent(
            baseName: stem,
            fileExtension: fileExtension,
            suffix: "_intent_\(UUID().uuidString)"
        )
        return outputDirectory.appending(path: filename, directoryHint: .notDirectory)
    }

    static func makeResultIntentFile(
        outputURL: URL,
        sourceFilename: String,
        fileExtension: String,
        contentType: UTType
    ) -> IntentFile {
        let stem = OutputPathUtilities.normalizedGeneratedBaseName(
            filenameStem(of: sourceFilename),
            fallback: "converted"
        )
        let filename = OutputPathUtilities.generatedFilenameComponent(
            baseName: stem,
            fileExtension: fileExtension
        )
        var file = IntentFile(
            fileURL: outputURL,
            filename: filename,
            type: contentType
        )
        file.removedOnCompletion = true
        return file
    }

    @available(iOS 27.0, macOS 27.0, *)
    static func longRunningOptions(prefersGPU: Bool) -> LongRunningTaskOptions {
        guard prefersGPU else { return [] }
        #if os(iOS)
        return BGTaskScheduler.supportedResources.contains(.gpu) ? [.requiresGPU] : []
        #else
        return [.requiresGPU]
        #endif
    }

    static func runCancellableOperation<T: Sendable>(
        bridge: IntentCancellationBridge,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let task = Task {
            try await operation()
        }
        bridge.setCancelAction {
            task.cancel()
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            bridge.cancel()
        }
    }

    private static func convertOneIntentFile(
        index: Int,
        inputFile: IntentFile,
        fallbackInputExtension: String,
        outputFileExtension: String,
        outputContentType: UTType,
        tracker: IntentProgressTracker,
        createdOutputURLs: IntentCreatedOutputCollector,
        convertSingle: @escaping @Sendable (
            _ inputURL: URL,
            _ outputURL: URL,
            _ onProgress: @escaping @Sendable (Double) async -> Void
        ) async throws -> URL
    ) async throws -> (index: Int, file: IntentFile) {
        try Task.checkCancellation()
        tracker.update(fileIndex: index, filename: inputFile.filename, fileProgress: 0.0)

        let materialized = try materializeInputURL(
            from: inputFile,
            fallbackExtension: fallbackInputExtension
        )
        defer {
            if materialized.ownsTemporaryFile {
                try? OutputPathUtilities.removeFileIfExists(at: materialized.url)
            }
        }

        let outputURL = try makeIntentOutputURL(
            sourceFilename: inputFile.filename,
            fileExtension: outputFileExtension
        )

        let convertedURL: URL
        do {
            convertedURL = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
                try await CloudAndStoragePreflight.ensureUbiquitousFileDownloaded(
                    at: materialized.url
                )
                let sourcePath = materialized.url.path(percentEncoded: false)
                guard FileManager.default.fileExists(atPath: sourcePath) else {
                    throw ConversionError.unreadableAsset
                }
                if let sizeBytes = FileRowMetadataLoader.fileSizeBytes(for: materialized.url),
                   sizeBytes <= 0 {
                    throw ConversionError.unreadableAsset
                }
                return try await convertSingle(materialized.url, outputURL) { fileProgress in
                    tracker.update(
                        fileIndex: index,
                        filename: inputFile.filename,
                        fileProgress: fileProgress
                    )
                }
            }
        } catch {
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            throw error
        }

        createdOutputURLs.append(convertedURL)
        tracker.update(fileIndex: index, filename: inputFile.filename, fileProgress: 1.0)
        let resultFile = makeResultIntentFile(
            outputURL: convertedURL,
            sourceFilename: inputFile.filename,
            fileExtension: outputFileExtension,
            contentType: outputContentType
        )
        return (index, resultFile)
    }

    static func convertBatch(
        files: [IntentFile],
        maxConcurrency: Int = 1,
        fallbackInputExtension: String,
        outputFileExtension: String,
        outputContentType: UTType,
        tracker: IntentProgressTracker,
        convertSingle: @escaping @Sendable (
            _ inputURL: URL,
            _ outputURL: URL,
            _ onProgress: @escaping @Sendable (Double) async -> Void
        ) async throws -> URL
    ) async throws -> [IntentFile] {
        let effectiveConcurrency = max(1, min(maxConcurrency, files.count))
        let threadsPerWorker = FFmpegExecutionBudget.recommendedThreadsPerWorker(
            activeWorkers: effectiveConcurrency
        )

        return try await FFmpegExecutionBudget.$activeBatchWorkerCount.withValue(effectiveConcurrency) {
            try await FFmpegExecutionBudget.$preferredThreadCount.withValue(threadsPerWorker) {
                let createdOutputURLs = IntentCreatedOutputCollector()

                do {
                    let orderedResults: [IntentFile]
                    if effectiveConcurrency == 1 {
                        var results: [IntentFile] = []
                        results.reserveCapacity(files.count)
                        for (index, inputFile) in files.enumerated() {
                            let converted = try await convertOneIntentFile(
                                index: index,
                                inputFile: inputFile,
                                fallbackInputExtension: fallbackInputExtension,
                                outputFileExtension: outputFileExtension,
                                outputContentType: outputContentType,
                                tracker: tracker,
                                createdOutputURLs: createdOutputURLs,
                                convertSingle: convertSingle
                            )
                            results.append(converted.file)
                        }
                        orderedResults = results
                    } else {
                        var indexedResults: [(index: Int, file: IntentFile)] = []
                        indexedResults.reserveCapacity(files.count)

                        try await withThrowingTaskGroup(
                            of: (index: Int, file: IntentFile).self
                        ) { group in
                            var nextIndex = 0
                            while nextIndex < effectiveConcurrency {
                                let itemIndex = nextIndex
                                let itemFile = files[itemIndex]
                                nextIndex += 1
                                group.addTask {
                                    try await convertOneIntentFile(
                                        index: itemIndex,
                                        inputFile: itemFile,
                                        fallbackInputExtension: fallbackInputExtension,
                                        outputFileExtension: outputFileExtension,
                                        outputContentType: outputContentType,
                                        tracker: tracker,
                                        createdOutputURLs: createdOutputURLs,
                                        convertSingle: convertSingle
                                    )
                                }
                            }

                            do {
                                while let completed = try await group.next() {
                                    indexedResults.append(completed)

                                    if nextIndex < files.count {
                                        let itemIndex = nextIndex
                                        let itemFile = files[itemIndex]
                                        nextIndex += 1
                                        group.addTask {
                                            try await convertOneIntentFile(
                                                index: itemIndex,
                                                inputFile: itemFile,
                                                fallbackInputExtension: fallbackInputExtension,
                                                outputFileExtension: outputFileExtension,
                                                outputContentType: outputContentType,
                                                tracker: tracker,
                                                createdOutputURLs: createdOutputURLs,
                                                convertSingle: convertSingle
                                            )
                                        }
                                    }
                                }
                            } catch {
                                group.cancelAll()
                                throw error
                            }
                        }

                        orderedResults = indexedResults
                            .sorted { $0.index < $1.index }
                            .map(\.file)
                    }

                    tracker.finish()
                    return orderedResults
                } catch {
                    createdOutputURLs.removeAll()
                    if case ConversionError.exportCancelled = error {
                        throw CancellationError()
                    }
                    throw error
                }
            }
        }
    }
}

extension ProgressReportingIntent {
    nonisolated func performBatchConversion(
        files: [IntentFile],
        progressTitle: String,
        prefersGPU: Bool,
        maxConcurrency: Int = 1,
        fallbackInputExtension: String,
        outputFileExtension: String,
        outputContentType: UTType,
        convertSingle: @escaping @Sendable (
            _ inputURL: URL,
            _ outputURL: URL,
            _ onProgress: @escaping @Sendable (Double) async -> Void
        ) async throws -> URL
    ) async throws -> [IntentFile] {
        guard !files.isEmpty else { return [] }
        Task.detached(priority: .utility) {
            MediaIntentFileSupport.cleanupOrphanedIntentOutputs()
        }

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
        #endif

        let tracker = IntentProgressTracker(
            progress: progress,
            totalFiles: files.count,
            title: progressTitle
        )
        let bridge = IntentCancellationBridge()

        let operation: @Sendable () async throws -> [IntentFile] = {
            try await MediaIntentFileSupport.convertBatch(
                files: files,
                maxConcurrency: maxConcurrency,
                fallbackInputExtension: fallbackInputExtension,
                outputFileExtension: outputFileExtension,
                outputContentType: outputContentType,
                tracker: tracker,
                convertSingle: convertSingle
            )
        }

        if #available(iOS 27.0, macOS 27.0, *), let longRunning = self as? any LongRunningIntent & CancellableIntent {
            let options = MediaIntentFileSupport.longRunningOptions(prefersGPU: prefersGPU)
            return try await longRunning.performBackgroundTask(options: options) {
                try await MediaIntentFileSupport.runCancellableOperation(bridge: bridge, operation: operation)
            } onCancel: { _ in
                bridge.cancel()
            }
        }

        if #available(iOS 26.4, macOS 26.4, *), let cancellable = self as? any CancellableIntent {
            return try await cancellable.withIntentCancellationHandler {
                try await MediaIntentFileSupport.runCancellableOperation(bridge: bridge, operation: operation)
            } onCancel: { _ in
                bridge.cancel()
            }
        }

        return try await MediaIntentFileSupport.runCancellableOperation(
            bridge: bridge,
            operation: operation
        )
    }
}
