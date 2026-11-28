#if os(macOS)
import Foundation

enum ProcessCommandRunner {
    final class ProcessCancellationController: @unchecked Sendable {
        private let queue = DispatchQueue(label: "myconverter.commandrunner.process")
        nonisolated(unsafe) private var process: Process?
        nonisolated(unsafe) private var isCancelled = false

        nonisolated init() {}

        nonisolated func registerProcessIfNotCancelled(_ process: Process) -> Bool {
            queue.sync {
                guard !isCancelled else { return false }
                self.process = process
                return true
            }
        }

        nonisolated func terminateIfCancelledAfterLaunch() {
            queue.sync {
                guard isCancelled, let process, process.isRunning else { return }
                process.terminate()
            }
        }

        nonisolated func clearProcess() {
            queue.sync {
                process = nil
            }
        }

        nonisolated func terminateIfNeeded() {
            queue.sync {
                isCancelled = true
                guard let process, process.isRunning else { return }
                process.terminate()
            }
        }
    }
}
#endif
