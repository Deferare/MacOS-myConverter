#if os(macOS)
import Darwin
import Foundation
import Synchronization

enum ProcessCommandRunner {
    private final class ActiveProcessRegistry: Sendable {
        nonisolated static let shared = ActiveProcessRegistry()

        private let controllersByID = Mutex<[UUID: ProcessCancellationController]>([:])

        nonisolated private init() {}

        nonisolated func register(_ controller: ProcessCancellationController) -> UUID {
            let id = UUID()
            controllersByID.withLock { $0[id] = controller }
            return id
        }

        nonisolated func unregister(_ id: UUID) {
            controllersByID.withLock { $0[id] = nil }
        }

        nonisolated func terminateAll() {
            let controllers = controllersByID.withLock { Array($0.values) }
            for controller in controllers {
                controller.terminateIfNeeded()
            }
        }
    }

    nonisolated static func terminateAllActiveProcesses() {
        ActiveProcessRegistry.shared.terminateAll()
    }

    final class ProcessCancellationController: Sendable {
        nonisolated private struct State: @unchecked Sendable {
            var process: Process?
            var registryID: UUID?
            var isCancelled = false
            var forceKillWorkItem: DispatchWorkItem?
        }

        private let state = Mutex(State())
        nonisolated private static let forceKillGraceNanoseconds: UInt64 = 350_000_000

        nonisolated init() {}

        deinit {
            if let registryID = state.withLock({ $0.registryID }) {
                ActiveProcessRegistry.shared.unregister(registryID)
            }
        }

        nonisolated var wasCancelled: Bool {
            state.withLock { $0.isCancelled }
        }

        nonisolated func registerProcessIfNotCancelled(_ process: Process) -> Bool {
            let registered = state.withLock { current -> Bool in
                guard !current.isCancelled else { return false }
                current.process = process
                return true
            }
            if registered {
                let id = ActiveProcessRegistry.shared.register(self)
                let shouldUnregister = state.withLock { current -> Bool in
                    if current.process === process {
                        current.registryID = id
                        return false
                    }
                    return true
                }
                if shouldUnregister {
                    ActiveProcessRegistry.shared.unregister(id)
                }
            }
            return registered
        }

        nonisolated func terminateIfCancelledAfterLaunch() {
            state.withLock { current in
                guard current.isCancelled else { return }
                terminateLocked(&current)
            }
        }

        nonisolated func clearProcess() {
            let removedID = state.withLock { current -> UUID? in
                current.forceKillWorkItem?.cancel()
                current.forceKillWorkItem = nil
                current.process = nil
                let id = current.registryID
                current.registryID = nil
                return id
            }
            if let removedID {
                ActiveProcessRegistry.shared.unregister(removedID)
            }
        }

        nonisolated func terminateIfNeeded() {
            state.withLock { current in
                current.isCancelled = true
                terminateLocked(&current)
            }
        }

        nonisolated private func terminateLocked(_ current: inout State) {
            guard let targetProcess = current.process, targetProcess.isRunning else { return }
            targetProcess.terminate()

            guard current.forceKillWorkItem == nil else { return }
            let workItem = DispatchWorkItem { [weak self, weak targetProcess] in
                guard let self, let targetProcess else { return }
                self.state.withLock { lockedState in
                    guard lockedState.process === targetProcess, targetProcess.isRunning else { return }
                    let pid = targetProcess.processIdentifier
                    if pid > 0 {
                        _ = Darwin.kill(pid, SIGKILL)
                    }
                }
            }
            current.forceKillWorkItem = workItem
            DispatchQueue.global(qos: .userInitiated).asyncAfter(
                deadline: .now() + .nanoseconds(Int(Self.forceKillGraceNanoseconds)),
                execute: workItem
            )
        }
    }
}
// MARK: - Sync

extension ProcessCommandRunner {
    nonisolated static func runCommandSync(
        path: String,
        arguments: [String]
    ) -> (terminationStatus: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(filePath: path, directoryHint: .notDirectory)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        let readHandle = outputPipe.fileHandleForReading
        let writeHandle = outputPipe.fileHandleForWriting
        defer {
            try? readHandle.close()
            try? writeHandle.close()
        }

        do {
            try process.run()
            try? writeHandle.close()
            let outputData = (try? readHandle.readToEnd()) ?? Data()
            process.waitUntilExit()
            let output = String(decoding: outputData, as: UTF8.self)
            return (process.terminationStatus, output)
        } catch {
            return (-1, error.localizedDescription)
        }
    }
}
#endif
