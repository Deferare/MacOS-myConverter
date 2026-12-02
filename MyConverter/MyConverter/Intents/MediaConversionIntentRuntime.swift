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
        var lastFileIndex: Int = -1
        var lastUnits: Int64 = -1
    }

    private let progress: Progress
    private let totalFiles: Int
    private let state = Mutex(State())

    init(progress: Progress, totalFiles: Int, title: String) {
        self.progress = progress
        self.totalFiles = max(1, totalFiles)
        progress.totalUnitCount = Int64(self.totalFiles) * 1000
        progress.completedUnitCount = 0
        progress.localizedDescription = title
        progress.localizedAdditionalDescription = ""
    }

    func update(fileIndex: Int, filename: String, fileProgress: Double) {
        let clamped = min(max(fileProgress, 0.0), 1.0)
        let units = Int64(fileIndex) * 1000 + Int64((clamped * 1000.0).rounded())
        let percent = Int((clamped * 100.0).rounded())
        let description = totalFiles > 1
            ? "\(fileIndex + 1)/\(totalFiles) · \(filename) (\(percent)%)"
            : "\(filename) (\(percent)%)"

        state.withLock { current in
            guard current.lastFileIndex != fileIndex || current.lastUnits != units else {
                return
            }
            current.lastFileIndex = fileIndex
            current.lastUnits = units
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

    static func makeIntentOutputURL(
        sourceFilename: String,
        fileExtension: String
    ) throws -> URL {
        let outputDirectory = URL.temporaryDirectory
            .appending(path: "IntentOutputs", directoryHint: .isDirectory)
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

    static func convertBatch(
        files: [IntentFile],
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
        var results: [IntentFile] = []
        results.reserveCapacity(files.count)
        var createdOutputURLs: [URL] = []
        createdOutputURLs.reserveCapacity(files.count)

        do {
            for (index, inputFile) in files.enumerated() {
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
                results.append(
                    makeResultIntentFile(
                        outputURL: convertedURL,
                        sourceFilename: inputFile.filename,
                        fileExtension: outputFileExtension,
                        contentType: outputContentType
                    )
                )
            }
        } catch {
            for url in createdOutputURLs {
                try? OutputPathUtilities.removeFileIfExists(at: url)
            }
            if case ConversionError.exportCancelled = error {
                throw CancellationError()
            }
            throw error
        }

        tracker.finish()
        return results
    }
}

extension ProgressReportingIntent {
    nonisolated func performBatchConversion(
        files: [IntentFile],
        progressTitle: String,
        prefersGPU: Bool,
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

        let tracker = IntentProgressTracker(
            progress: progress,
            totalFiles: files.count,
            title: progressTitle
        )
        let bridge = IntentCancellationBridge()

        let operation: @Sendable () async throws -> [IntentFile] = {
            try await MediaIntentFileSupport.convertBatch(
                files: files,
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
