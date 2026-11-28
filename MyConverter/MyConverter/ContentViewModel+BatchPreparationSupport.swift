import Foundation

extension ContentViewModel {
    nonisolated private static let maxConcurrentPreparationTasks = 4

    @concurrent static func collectPreparedSourceValues<Value: Sendable>(
        from preparedSources: [PreparedSourceConversion],
        buildValue: @escaping @Sendable (PreparedSourceConversion) async -> Value
    ) async -> [String: Value] {
        guard !preparedSources.isEmpty else { return [:] }

        return await withTaskGroup(
            of: (String, Value)?.self,
            returning: [String: Value].self
        ) { group in
            var iterator = preparedSources.makeIterator()
            var prepared: [String: Value] = [:]
            prepared.reserveCapacity(preparedSources.count)

            func enqueueNext() {
                guard !Task.isCancelled, let preparedSource = iterator.next() else { return }
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    return await SecurityScopedResourceAccess.withAccess(to: preparedSource.sourceURL) {
                        guard !Task.isCancelled else { return nil }
                        let value = await buildValue(preparedSource)
                        return (preparedSource.sourceID, value)
                    }
                }
            }

            for _ in 0..<min(maxConcurrentPreparationTasks, preparedSources.count) {
                enqueueNext()
            }

            for await result in group {
                if let (sourceID, value) = result {
                    prepared[sourceID] = value
                }
                enqueueNext()
            }
            return prepared
        }
    }

    @concurrent static func prepareBatchExecutionEnvironment<Value: Sendable>(
        preparedSources: [PreparedSourceConversion],
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider(),
        makeFFmpegContext: @escaping @Sendable (any FFmpegRuntimeProviding) -> FFmpegExecutionContext?,
        buildValue: @escaping @Sendable (PreparedSourceConversion) async -> Value,
        makeEnvironment: @escaping @Sendable (FFmpegExecutionContext?, [String: Value]) -> BatchExecutionEnvironment
    ) async -> BatchExecutionEnvironment {
        let ffmpegContext = makeFFmpegContext(runtimeProvider)
        let preparedValues = await collectPreparedSourceValues(
            from: preparedSources,
            buildValue: buildValue
        )
        return makeEnvironment(ffmpegContext, preparedValues)
    }
}
