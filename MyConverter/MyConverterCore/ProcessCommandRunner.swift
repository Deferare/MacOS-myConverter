#if os(macOS)
import Darwin
import Foundation

enum ProcessCommandRunner {
    private final class ActiveProcessRegistry: @unchecked Sendable {
        nonisolated static let shared = ActiveProcessRegistry()

        private let queue = DispatchQueue(label: "myconverter.commandrunner.active.registry")
        nonisolated(unsafe) private var controllersByID: [UUID: ProcessCancellationController] = [:]

        nonisolated private init() {}

        nonisolated func register(_ controller: ProcessCancellationController) -> UUID {
            let id = UUID()
            queue.sync {
                controllersByID[id] = controller
            }
            return id
        }

        nonisolated func unregister(_ id: UUID) {
            queue.sync {
                controllersByID[id] = nil
            }
        }

        nonisolated func terminateAll() {
            let controllers = queue.sync { Array(controllersByID.values) }
            for controller in controllers {
                controller.terminateIfNeeded()
            }
        }
    }

    nonisolated static func terminateAllActiveProcesses() {
        ActiveProcessRegistry.shared.terminateAll()
    }

    final class ProcessCancellationController: @unchecked Sendable {
        private let queue = DispatchQueue(label: "myconverter.commandrunner.process")
        nonisolated(unsafe) private var process: Process?
        nonisolated(unsafe) private var registryID: UUID?
        nonisolated(unsafe) private var isCancelled = false
        nonisolated(unsafe) private var forceKillWorkItem: DispatchWorkItem?
        nonisolated private static let forceKillGraceNanoseconds: UInt64 = 350_000_000

        nonisolated init() {}

        deinit {
            if let registryID {
                ActiveProcessRegistry.shared.unregister(registryID)
            }
        }

        nonisolated var wasCancelled: Bool {
            queue.sync { isCancelled }
        }

        nonisolated func registerProcessIfNotCancelled(_ process: Process) -> Bool {
            let registered = queue.sync { () -> Bool in
                guard !isCancelled else { return false }
                self.process = process
                return true
            }
            if registered {
                let id = ActiveProcessRegistry.shared.register(self)
                queue.sync {
                    if self.process === process {
                        self.registryID = id
                    } else {
                        ActiveProcessRegistry.shared.unregister(id)
                    }
                }
            }
            return registered
        }

        nonisolated func terminateIfCancelledAfterLaunch() {
            queue.sync {
                guard isCancelled else { return }
                terminateLocked()
            }
        }

        nonisolated func clearProcess() {
            let removedID = queue.sync { () -> UUID? in
                forceKillWorkItem?.cancel()
                forceKillWorkItem = nil
                process = nil
                let id = registryID
                registryID = nil
                return id
            }
            if let removedID {
                ActiveProcessRegistry.shared.unregister(removedID)
            }
        }

        nonisolated func terminateIfNeeded() {
            queue.sync {
                isCancelled = true
                terminateLocked()
            }
        }

        nonisolated private func terminateLocked() {
            guard let targetProcess = process, targetProcess.isRunning else { return }
            targetProcess.terminate()

            guard forceKillWorkItem == nil else { return }
            let workItem = DispatchWorkItem { [weak self, weak targetProcess] in
                guard let self, let targetProcess else { return }
                self.queue.sync {
                    guard self.process === targetProcess, targetProcess.isRunning else { return }
                    let pid = targetProcess.processIdentifier
                    if pid > 0 {
                        _ = Darwin.kill(pid, SIGKILL)
                    }
                }
            }
            forceKillWorkItem = workItem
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
        process.executableURL = URL(fileURLWithPath: path)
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
