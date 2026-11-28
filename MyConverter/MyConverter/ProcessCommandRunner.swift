#if os(macOS)
import Darwin
import Foundation

enum ProcessCommandRunner {
    final class ProcessCancellationController: @unchecked Sendable {
        private let queue = DispatchQueue(label: "myconverter.commandrunner.process")
        nonisolated(unsafe) private var process: Process?
        nonisolated(unsafe) private var isCancelled = false
        nonisolated(unsafe) private var forceKillWorkItem: DispatchWorkItem?
        nonisolated private static let forceKillGraceNanoseconds: UInt64 = 350_000_000

        nonisolated init() {}

        nonisolated var wasCancelled: Bool {
            queue.sync { isCancelled }
        }

        nonisolated func registerProcessIfNotCancelled(_ process: Process) -> Bool {
            queue.sync {
                guard !isCancelled else { return false }
                self.process = process
                return true
            }
        }

        nonisolated func terminateIfCancelledAfterLaunch() {
            queue.sync {
                guard isCancelled else { return }
                terminateLocked()
            }
        }

        nonisolated func clearProcess() {
            queue.sync {
                forceKillWorkItem?.cancel()
                forceKillWorkItem = nil
                process = nil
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
#endif
