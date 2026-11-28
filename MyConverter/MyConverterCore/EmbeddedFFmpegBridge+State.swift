#if os(iOS) && MYCONVERTER_IOS_FFMPEG_BRIDGE
import Darwin
import FFmpegSupport
import Foundation

extension EmbeddedFFmpegBridge {
    struct BridgeExecutionState: Sendable {
        var activeExecutionID: UUID?
        var activeWasCancelled = false
        var executionThreadRawValue: UInt?
        var inputWriteDescriptor: Int32 = -1
        var hasInstalledSignalHandler = false
        var pendingExecutionIDs: Set<UUID> = []
        var cancelledExecutionIDs: Set<UUID> = []
    }

    nonisolated static let executionLock = NSLock()
    nonisolated static let stateQueue = DispatchQueue(label: "myconverter.ffmpeg.bridge.state")
    nonisolated(unsafe) static var executionState = BridgeExecutionState()

    nonisolated static func currentExecutionState() -> BridgeExecutionState {
        stateQueue.sync { executionState }
    }

    nonisolated static func updateExecutionState<Result>(
        _ update: (inout BridgeExecutionState) -> Result
    ) -> Result {
        stateQueue.sync {
            update(&executionState)
        }
    }

    nonisolated static func registerPendingExecution(_ executionID: UUID) {
        updateExecutionState { state in
            _ = state.pendingExecutionIDs.insert(executionID)
        }
    }

    nonisolated static func isExecutionCancelled(_ executionID: UUID) -> Bool {
        stateQueue.sync {
            if executionState.activeExecutionID == executionID {
                return executionState.activeWasCancelled
            }
            return executionState.cancelledExecutionIDs.contains(executionID)
        }
    }

    nonisolated static func executionThread(
        from rawValue: UInt?
    ) -> pthread_t? {
        rawValue.flatMap { pthread_t(bitPattern: $0) }
    }

    nonisolated static func cancelCurrentCommand() {
        cancelCommand(executionID: nil)
    }

    nonisolated static func cancelCommand(executionID: UUID?) {
        stateQueue.sync {
            if let executionID {
                if executionState.activeExecutionID == executionID {
                    executionState.activeWasCancelled = true
                } else {
                    if executionState.pendingExecutionIDs.contains(executionID) {
                        executionState.cancelledExecutionIDs.insert(executionID)
                    }
                    return
                }
            } else {
                guard executionState.activeExecutionID != nil else { return }
                executionState.activeWasCancelled = true
            }

            let inputWriteDescriptor = executionState.inputWriteDescriptor
            if inputWriteDescriptor >= 0 {
                let bytes = Array("q\n".utf8)
                _ = bytes.withUnsafeBytes { buffer in
                    write(inputWriteDescriptor, buffer.baseAddress, buffer.count)
                }
            }

            if executionState.hasInstalledSignalHandler,
               let thread = executionThread(from: executionState.executionThreadRawValue) {
                pthread_kill(thread, SIGINT)
            }
        }
    }
}
#endif
