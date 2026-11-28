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
