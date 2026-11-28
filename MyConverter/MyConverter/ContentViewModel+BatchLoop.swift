import Foundation

extension ContentViewModel {
    enum PreparedSourceExecutionResult: Sendable {
        case saved(URL)
        case skipped(String)
    }

    func withSourceSecurityScope<T>(
        for sourceURL: URL,
        operation: () async throws -> T
    ) async rethrows -> T {
        try await SecurityScopedResourceAccess.withAccess(to: sourceURL, operation: operation)
    }

    func processPreparedSourceConversion(
        _ preparedSource: PreparedSourceConversion,
        batchEnvironment: BatchExecutionEnvironment,
        validate: @escaping (PreparedSourceConversion, BatchExecutionEnvironment) async -> String?,
        runConversion: @escaping () async throws -> URL
    ) async throws -> PreparedSourceExecutionResult {
        try await withSourceSecurityScope(for: preparedSource.sourceURL) {
            if let validationMessage = await validate(preparedSource, batchEnvironment) {
                return .skipped(
                    "\(preparedSource.sourceURL.lastPathComponent): \(validationMessage)"
                )
            }

            let workingOutputURL = preparedSource.workingOutputURL
            let directoryAccessURL = preparedSource.destinationDirectoryAccessURL
            defer {
                SecurityScopedResourceAccess.withAccess(to: directoryAccessURL) {
                    BatchConversionSupport.cleanupWorkingOutputIfNeeded(workingOutputURL)
                }
            }

            let output = try await runConversion()
            try Task.checkCancellation()

            let savedURL = try await throwingDetachedTaskValue(priority: .userInitiated) {
                try BatchConversionSupport.savePreparedConvertedOutput(
                    from: output,
                    preparedSource: preparedSource
                )
            }
            return .saved(savedURL)
        }
    }

    func runBatchConversionLoop(
        preparedSources: [PreparedSourceConversion],
        batchEnvironment: BatchExecutionEnvironment,
        maxConcurrency: Int = 1,
        validate: @escaping (PreparedSourceConversion, BatchExecutionEnvironment) async -> String?,
        runConversion: @escaping (PreparedSourceConversion, BatchExecutionEnvironment, Int, Int) async throws -> URL,
        onSavedOutput: @escaping (URL, URL) -> Void,
        onSourceProcessed: @escaping (URL) -> Void,
        onItemProgressCompleted: @escaping (Int, Int) -> Void = { _, _ in },
        onBatchIndexChanged: @escaping (Int) -> Void
    ) async throws -> [String] {
        let totalCount = max(preparedSources.count, 1)
        let effectiveConcurrency = max(1, min(maxConcurrency, preparedSources.count))

        if effectiveConcurrency == 1 {
            var skippedEntries: [String] = []
            for (index, preparedSource) in preparedSources.enumerated() {
                try Task.checkCancellation()
                onBatchIndexChanged(index + 1)

                let result = try await executeSingleBatchElement(
                    index: index,
                    totalCount: totalCount,
                    allowSkipOnFailure: preparedSources.count > 1,
                    preparedSource: preparedSource,
                    batchEnvironment: batchEnvironment,
                    validate: validate,
                    runConversion: runConversion
                )

                onItemProgressCompleted(index, totalCount)
                switch result {
                case let .skipped(skippedEntry):
                    skippedEntries.append(skippedEntry)
                case let .saved(savedURL):
                    onSavedOutput(preparedSource.sourceURL, savedURL)
                }
                onSourceProcessed(preparedSource.sourceURL)
            }
            return skippedEntries
        }

        onBatchIndexChanged(1)
        var skippedByIndex: [(index: Int, entry: String)] = []
        var completedCount = 0

        try await withThrowingTaskGroup(
            of: (index: Int, sourceURL: URL, result: PreparedSourceExecutionResult).self
        ) { group in
            var nextIndex = 0

            func enqueueNext() {
                guard nextIndex < preparedSources.count else { return }
                let itemIndex = nextIndex
                let itemSource = preparedSources[itemIndex]
                nextIndex += 1

                group.addTask { @MainActor in
                    try Task.checkCancellation()
                    let result = try await self.executeSingleBatchElement(
                        index: itemIndex,
                        totalCount: totalCount,
                        allowSkipOnFailure: preparedSources.count > 1,
                        preparedSource: itemSource,
                        batchEnvironment: batchEnvironment,
                        validate: validate,
                        runConversion: runConversion
                    )
                    return (itemIndex, itemSource.sourceURL, result)
                }
            }

            for _ in 0..<effectiveConcurrency {
                enqueueNext()
            }

            do {
                while let completed = try await group.next() {
                    completedCount += 1
                    onItemProgressCompleted(completed.index, totalCount)
                    switch completed.result {
                    case let .skipped(skippedEntry):
                        skippedByIndex.append((completed.index, skippedEntry))
                    case let .saved(savedURL):
                        onSavedOutput(completed.sourceURL, savedURL)
                    }
                    onSourceProcessed(completed.sourceURL)
                    onBatchIndexChanged(min(completedCount + 1, totalCount))
                    enqueueNext()
                }
            } catch {
                group.cancelAll()
                throw error
            }
        }

        return skippedByIndex
            .sorted { $0.index < $1.index }
            .map(\.entry)
    }

    private func executeSingleBatchElement(
        index: Int,
        totalCount: Int,
        allowSkipOnFailure: Bool,
        preparedSource: PreparedSourceConversion,
        batchEnvironment: BatchExecutionEnvironment,
        validate: @escaping (PreparedSourceConversion, BatchExecutionEnvironment) async -> String?,
        runConversion: @escaping (PreparedSourceConversion, BatchExecutionEnvironment, Int, Int) async throws -> URL
    ) async throws -> PreparedSourceExecutionResult {
        do {
            return try await processPreparedSourceConversion(
                preparedSource,
                batchEnvironment: batchEnvironment,
                validate: validate,
                runConversion: {
                    try await runConversion(
                        preparedSource,
                        batchEnvironment,
                        index,
                        totalCount
                    )
                }
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch ConversionError.exportCancelled {
            throw ConversionError.exportCancelled
        } catch {
            guard allowSkipOnFailure else {
                throw error
            }
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return .skipped("\(preparedSource.sourceURL.lastPathComponent): \(message)")
        }
    }
}
