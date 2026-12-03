import Foundation
import Synchronization

enum FFmpegStagingSupport {
    struct StagedInputLease: Sendable {
        let id: UUID
        let cacheKey: String
        let stagedURL: URL
        let ownsStagedFile: Bool

        nonisolated init(
            id: UUID = UUID(),
            cacheKey: String,
            stagedURL: URL,
            ownsStagedFile: Bool = true
        ) {
            self.id = id
            self.cacheKey = cacheKey
            self.stagedURL = stagedURL
            self.ownsStagedFile = ownsStagedFile
        }
    }

    final class InFlightLease: @unchecked Sendable {
        nonisolated let group: DispatchGroup
        nonisolated(unsafe) var result: Result<StagedInputLease, Error>?
        nonisolated(unsafe) var waiterCount = 0
        nonisolated(unsafe) var asyncWaiters: [UUID: CheckedContinuation<StagedInputLease, Error>] = [:]

        nonisolated init() {
            group = DispatchGroup()
            group.enter()
        }
    }

    struct LeaseStoreState: Sendable {
        var activeLeases: [String: ActiveLease] = [:]
        var inFlightLeases: [String: InFlightLease] = [:]
    }

    nonisolated static let leaseStore = Mutex(LeaseStoreState())

    // Dedicated concurrent queue keeps blocking hard-link, sandbox probe, and multi-GB
    // cross-volume staging copies off Swift Concurrency's cooperative thread pool.
    nonisolated private static let stagingQueue = DispatchQueue(
        label: "myconverter.ffmpeg.staging",
        qos: .userInitiated,
        attributes: .concurrent
    )

    nonisolated static func withStagedInput<T>(
        for inputURL: URL,
        makeError: (Int32, String) -> Error,
        operation: (URL) async throws -> T
    ) async throws -> T {
        let lease = try await acquireLeaseAsync(for: inputURL, makeError: makeError)
        defer {
            releaseLease(lease)
        }
        return try await operation(lease.stagedURL)
    }

    nonisolated static func withStagedInputSync<T>(
        for inputURL: URL,
        makeError: (Int32, String) -> Error,
        operation: (URL) throws -> T
    ) throws -> T {
        let lease = try acquireLease(for: inputURL, makeError: makeError)
        defer {
            releaseLease(lease)
        }
        return try operation(lease.stagedURL)
    }
}

// MARK: - LeaseLifecycle

extension FFmpegStagingSupport {
    enum LeaseAcquisition {
        case active(StagedInputLease)
        case wait(InFlightLease)
        case create(InFlightLease)
    }

    struct ActiveLease: Sendable {
        let lease: StagedInputLease
        var referenceCount: Int
        let retainedSecurityScopedURL: URL?
    }

    nonisolated static func acquireLeaseAsync(
        for inputURL: URL,
        makeError: (Int32, String) -> Error
    ) async throws -> StagedInputLease {
        let cacheKey = makeCacheKey(for: inputURL)
        let acquisition = leaseStore.withLock { store -> LeaseAcquisition in
            if var active = store.activeLeases[cacheKey] {
                if !active.lease.ownsStagedFile
                    || FileManager.default.fileExists(atPath: active.lease.stagedURL.path(percentEncoded: false)) {
                    active.referenceCount += 1
                    store.activeLeases[cacheKey] = active
                    return .active(active.lease)
                }
                store.activeLeases[cacheKey] = nil
            }

            if let existing = store.inFlightLeases[cacheKey] {
                existing.waiterCount += 1
                return .wait(existing)
            }

            let created = InFlightLease()
            store.inFlightLeases[cacheKey] = created
            return .create(created)
        }

        switch acquisition {
        case .active(let lease):
            PerformanceSignpost.event("FFmpegStageReuse", message: inputURL.lastPathComponent)
            return lease
        case .wait(let inFlight):
            return try await waitForLeaseAsync(inFlight, cacheKey: cacheKey, sourceURL: inputURL)
        case .create(let inFlight):
            return try await createLeaseAsync(
                inFlight,
                cacheKey: cacheKey,
                inputURL: inputURL,
                makeError: makeError
            )
        }
    }

    nonisolated static func acquireLease(
        for inputURL: URL,
        makeError: (Int32, String) -> Error
    ) throws -> StagedInputLease {
        let cacheKey = makeCacheKey(for: inputURL)
        let acquisition = leaseStore.withLock { store -> LeaseAcquisition in
            if var active = store.activeLeases[cacheKey] {
                if !active.lease.ownsStagedFile
                    || FileManager.default.fileExists(atPath: active.lease.stagedURL.path(percentEncoded: false)) {
                    active.referenceCount += 1
                    store.activeLeases[cacheKey] = active
                    return .active(active.lease)
                }
                store.activeLeases[cacheKey] = nil
            }

            if let existing = store.inFlightLeases[cacheKey] {
                existing.waiterCount += 1
                return .wait(existing)
            }

            let created = InFlightLease()
            store.inFlightLeases[cacheKey] = created
            return .create(created)
        }

        switch acquisition {
        case .active(let lease):
            PerformanceSignpost.event("FFmpegStageReuse", message: inputURL.lastPathComponent)
            return lease
        case .wait(let inFlight):
            return try waitForLease(inFlight, cacheKey: cacheKey, sourceURL: inputURL)
        case .create(let inFlight):
            return try createLease(
                inFlight,
                cacheKey: cacheKey,
                inputURL: inputURL,
                makeError: makeError
            )
        }
    }

    nonisolated static func releaseLease(_ lease: StagedInputLease) {
        let releasedAction: (removalURL: URL?, retainedSecurityScopedURL: URL?) = leaseStore.withLock { store in
            guard var active = store.activeLeases[lease.cacheKey],
                  active.lease.id == lease.id else {
                return (nil, nil)
            }
            active.referenceCount -= 1
            if active.referenceCount > 0 {
                store.activeLeases[lease.cacheKey] = active
                return (nil, nil)
            }

            store.activeLeases[lease.cacheKey] = nil
            let removalURL = active.lease.ownsStagedFile ? active.lease.stagedURL : nil
            return (removalURL, active.retainedSecurityScopedURL)
        }

        if let securityScopedURL = releasedAction.retainedSecurityScopedURL {
            securityScopedURL.stopAccessingSecurityScopedResource()
        }

        guard let removalURL = releasedAction.removalURL,
              OutputPathUtilities.isManagedStagingFileURL(removalURL) else {
            return
        }
        try? OutputPathUtilities.removeFileIfExists(at: removalURL)
        PerformanceSignpost.event("FFmpegStageRelease", message: removalURL.lastPathComponent)
    }

    nonisolated static func createPreparedStagedInput(
        for inputURL: URL,
        makeError: (Int32, String) -> Error
    ) throws -> OutputPathUtilities.PreparedStagedInput {
        do {
            return try OutputPathUtilities.prepareStagedInput(for: inputURL)
        } catch {
            switch error {
            case .stagingDirectoryCreationFailed(let path, let message):
                throw makeError(
                    -1,
                    "Failed to prepare ffmpeg staging directory (\(path)): \(message)"
                )
            case .stagingCopyFailed(let sourcePath, let destinationPath, let message):
                throw makeError(
                    -1,
                    "Failed to stage input file for ffmpeg. Source: \(sourcePath), Destination: \(destinationPath), Detail: \(message)"
                )
            }
        }
    }

    nonisolated static func makeCacheKey(for inputURL: URL) -> String {
        SecurityScopedResourceAccess.withAccess(to: inputURL) {
            OutputPathUtilities.fileFingerprint(for: inputURL)
        }
    }

    nonisolated static func waitForLeaseAsync(
        _ inFlight: InFlightLease,
        cacheKey _: String,
        sourceURL: URL
    ) async throws -> StagedInputLease {
        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let immediateOutcome: Result<StagedInputLease, Error>? = leaseStore.withLock { _ in
                    if let resolvedResult = inFlight.result {
                        return resolvedResult
                    }
                    if Task.isCancelled {
                        inFlight.waiterCount = max(0, inFlight.waiterCount - 1)
                        return .failure(CancellationError())
                    }
                    inFlight.asyncWaiters[waiterID] = continuation
                    return nil
                }

                if let immediateOutcome {
                    switch immediateOutcome {
                    case .success(let lease):
                        PerformanceSignpost.event("FFmpegStageReuse", message: sourceURL.lastPathComponent)
                        continuation.resume(returning: lease)
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            let cancelledContinuation: CheckedContinuation<StagedInputLease, Error>? = leaseStore.withLock { _ in
                guard let continuation = inFlight.asyncWaiters.removeValue(forKey: waiterID) else {
                    return nil
                }
                inFlight.waiterCount = max(0, inFlight.waiterCount - 1)
                return continuation
            }
            cancelledContinuation?.resume(throwing: CancellationError())
        }
    }

    nonisolated static func waitForLease(
        _ inFlight: InFlightLease,
        cacheKey _: String,
        sourceURL: URL
    ) throws -> StagedInputLease {
        inFlight.group.wait()

        let resolvedResult: Result<StagedInputLease, Error>? = leaseStore.withLock { _ in
            inFlight.result
        }

        if let resolvedResult {
            let lease = try resolvedResult.get()
            PerformanceSignpost.event("FFmpegStageReuse", message: sourceURL.lastPathComponent)
            return lease
        }

        throw makeInFlightResolutionError(for: sourceURL)
    }

    nonisolated static func createLeaseAsync(
        _ inFlight: InFlightLease,
        cacheKey: String,
        inputURL: URL,
        makeError: (Int32, String) -> Error
    ) async throws -> StagedInputLease {
        let token = PerformanceSignpost.begin("FFmpegStageInput", message: inputURL.lastPathComponent)
        let preparationOutcome: Result<OutputPathUtilities.PreparedStagedInput, any Error> = await withCheckedContinuation { continuation in
            stagingQueue.async {
                do {
                    let prepared = try OutputPathUtilities.prepareStagedInput(for: inputURL)
                    continuation.resume(returning: .success(prepared))
                } catch {
                    continuation.resume(returning: .failure(error))
                }
            }
        }

        let result: Result<StagedInputLease, Error>
        var retainedSecurityScopedURL: URL?
        switch preparationOutcome {
        case .success(let prepared):
            if !prepared.ownsStagedFile && inputURL.startAccessingSecurityScopedResource() {
                retainedSecurityScopedURL = inputURL
            }
            let lease = StagedInputLease(
                cacheKey: cacheKey,
                stagedURL: prepared.url,
                ownsStagedFile: prepared.ownsStagedFile
            )
            result = .success(lease)
            PerformanceSignpost.end(
                "FFmpegStageInput",
                token: token,
                message: prepared.ownsStagedFile ? inputURL.lastPathComponent : "direct:\(inputURL.lastPathComponent)"
            )
        case .failure(let error):
            let mappedError: Error
            if let stagingError = error as? OutputPathUtilities.StagedInputError {
                switch stagingError {
                case .stagingDirectoryCreationFailed(let path, let message):
                    mappedError = makeError(
                        -1,
                        "Failed to prepare ffmpeg staging directory (\(path)): \(message)"
                    )
                case .stagingCopyFailed(let sourcePath, let destinationPath, let message):
                    mappedError = makeError(
                        -1,
                        "Failed to stage input file for ffmpeg. Source: \(sourcePath), Destination: \(destinationPath), Detail: \(message)"
                    )
                }
            } else {
                mappedError = makeError(-1, error.localizedDescription)
            }
            result = .failure(mappedError)
            PerformanceSignpost.end("FFmpegStageInput", token: token, message: "failed")
        }

        return try finishLeaseCreation(
            inFlight,
            cacheKey: cacheKey,
            inputURL: inputURL,
            result: result,
            retainedSecurityScopedURL: retainedSecurityScopedURL
        )
    }

    nonisolated static func createLease(
        _ inFlight: InFlightLease,
        cacheKey: String,
        inputURL: URL,
        makeError: (Int32, String) -> Error
    ) throws -> StagedInputLease {
        let token = PerformanceSignpost.begin("FFmpegStageInput", message: inputURL.lastPathComponent)
        let result: Result<StagedInputLease, Error>
        var retainedSecurityScopedURL: URL?
        do {
            let prepared = try createPreparedStagedInput(for: inputURL, makeError: makeError)
            if !prepared.ownsStagedFile && inputURL.startAccessingSecurityScopedResource() {
                retainedSecurityScopedURL = inputURL
            }
            let lease = StagedInputLease(
                cacheKey: cacheKey,
                stagedURL: prepared.url,
                ownsStagedFile: prepared.ownsStagedFile
            )
            result = .success(lease)
            PerformanceSignpost.end(
                "FFmpegStageInput",
                token: token,
                message: prepared.ownsStagedFile ? inputURL.lastPathComponent : "direct:\(inputURL.lastPathComponent)"
            )
        } catch {
            result = .failure(error)
            PerformanceSignpost.end("FFmpegStageInput", token: token, message: "failed")
        }

        return try finishLeaseCreation(
            inFlight,
            cacheKey: cacheKey,
            inputURL: inputURL,
            result: result,
            retainedSecurityScopedURL: retainedSecurityScopedURL
        )
    }

    nonisolated private static func finishLeaseCreation(
        _ inFlight: InFlightLease,
        cacheKey: String,
        inputURL: URL,
        result: Result<StagedInputLease, Error>,
        retainedSecurityScopedURL: URL?
    ) throws -> StagedInputLease {
        let pendingAsyncWaiters: [CheckedContinuation<StagedInputLease, Error>] = leaseStore.withLock { store in
            if case let .success(lease) = result {
                store.activeLeases[cacheKey] = ActiveLease(
                    lease: lease,
                    referenceCount: 1 + inFlight.waiterCount,
                    retainedSecurityScopedURL: retainedSecurityScopedURL
                )
            }
            inFlight.result = result
            let waiters = Array(inFlight.asyncWaiters.values)
            inFlight.asyncWaiters.removeAll()
            store.inFlightLeases[cacheKey] = nil
            inFlight.group.leave()
            return waiters
        }

        for continuation in pendingAsyncWaiters {
            switch result {
            case .success(let lease):
                PerformanceSignpost.event("FFmpegStageReuse", message: inputURL.lastPathComponent)
                continuation.resume(returning: lease)
            case .failure(let error):
                continuation.resume(throwing: error)
            }
        }

        switch result {
        case .success(let lease):
            PerformanceSignpost.event("FFmpegStageCreate", message: inputURL.lastPathComponent)
            return lease
        case .failure(let error):
            throw error
        }
    }

    nonisolated static func makeInFlightResolutionError(for inputURL: URL) -> Error {
        NSError(
            domain: "FFmpegStagingSupport",
            code: -1,
            userInfo: [
                NSLocalizedDescriptionKey: "Staged input did not resolve for \(inputURL.lastPathComponent)."
            ]
        )
    }
}
