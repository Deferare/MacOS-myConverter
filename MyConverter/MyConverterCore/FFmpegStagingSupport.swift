import Foundation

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

        nonisolated init() {
            group = DispatchGroup()
            group.enter()
        }
    }

    nonisolated static let leaseQueue = DispatchQueue(label: "myconverter.ffmpeg.staging.lease")
    nonisolated(unsafe) static var activeLeases: [String: ActiveLease] = [:]
    nonisolated(unsafe) static var inFlightLeases: [String: InFlightLease] = [:]

    nonisolated static func withStagedInput<T>(
        for inputURL: URL,
        makeError: (Int32, String) -> Error,
        operation: (URL) async throws -> T
    ) async throws -> T {
        let lease = try acquireLease(for: inputURL, makeError: makeError)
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

    struct ActiveLease {
        let lease: StagedInputLease
        var referenceCount: Int
        let retainedSecurityScopedURL: URL?
    }

    nonisolated static func acquireLease(
        for inputURL: URL,
        makeError: (Int32, String) -> Error
    ) throws -> StagedInputLease {
        let cacheKey = makeCacheKey(for: inputURL)
        let acquisition = leaseQueue.sync { () -> LeaseAcquisition in
            if var active = activeLeases[cacheKey] {
                active.referenceCount += 1
                activeLeases[cacheKey] = active
                return .active(active.lease)
            }

            if let existing = inFlightLeases[cacheKey] {
                existing.waiterCount += 1
                return .wait(existing)
            }

            let created = InFlightLease()
            inFlightLeases[cacheKey] = created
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
        let releasedAction: (removalURL: URL?, retainedSecurityScopedURL: URL?) = leaseQueue.sync {
            guard var active = activeLeases[lease.cacheKey],
                  active.lease.id == lease.id else {
                return (nil, nil)
            }
            active.referenceCount -= 1
            if active.referenceCount > 0 {
                activeLeases[lease.cacheKey] = active
                return (nil, nil)
            }

            activeLeases[lease.cacheKey] = nil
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
        } catch let stagingError as OutputPathUtilities.StagedInputError {
            switch stagingError {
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
        } catch {
            throw makeError(
                -1,
                "Failed to stage input file for ffmpeg: \(error.localizedDescription)"
            )
        }
    }

    nonisolated static func makeCacheKey(for inputURL: URL) -> String {
        SecurityScopedResourceAccess.withAccess(to: inputURL) {
            OutputPathUtilities.fileFingerprint(for: inputURL)
        }
    }

    nonisolated static func waitForLease(
        _ inFlight: InFlightLease,
        cacheKey _: String,
        sourceURL: URL
    ) throws -> StagedInputLease {
        inFlight.group.wait()

        let resolvedResult: Result<StagedInputLease, Error>? = leaseQueue.sync {
            inFlight.result
        }

        if let resolvedResult {
            let lease = try resolvedResult.get()
            PerformanceSignpost.event("FFmpegStageReuse", message: sourceURL.lastPathComponent)
            return lease
        }

        throw makeInFlightResolutionError(for: sourceURL)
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

        leaseQueue.sync {
            if case let .success(lease) = result {
                activeLeases[cacheKey] = ActiveLease(
                    lease: lease,
                    referenceCount: 1 + inFlight.waiterCount,
                    retainedSecurityScopedURL: retainedSecurityScopedURL
                )
            }
            inFlight.result = result
            inFlightLeases[cacheKey] = nil
            inFlight.group.leave()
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
