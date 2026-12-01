#if os(iOS)
import BackgroundTasks
import Foundation
import os
import Synchronization
import UIKit

nonisolated final class IOSContinuedConversionTaskManager: Sendable {
    static let shared = IOSContinuedConversionTaskManager()
    static let taskIdentifier = "com.deferare.MyConverter.batchConversion"
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.deferare.MyConverter",
        category: "BackgroundTask"
    )

    private nonisolated struct UncheckedSendableContinuedTask: @unchecked Sendable {
        let task: BGContinuedProcessingTask
    }

    private nonisolated struct SessionRegistration: Sendable {
        let id: UUID
        let title: String
        var subtitle: String
        var progressFraction: Double
        var onExpiration: @Sendable () -> Void
    }

    private nonisolated struct ManagerState: Sendable {
        var didRegister = false
        var activeSessions: [UUID: SessionRegistration] = [:]
        var sessionOrder: [UUID] = []
        var continuedTask: UncheckedSendableContinuedTask?
        var hasPendingContinuedRequest = false
        var fallbackBackgroundTaskID: UIBackgroundTaskIdentifier = .invalid
        var anySessionFailed = false
    }

    private let state = Mutex(ManagerState())

    private init() {}

    func registerIfNeeded() {
        let shouldRegister = state.withLock { current -> Bool in
            guard !current.didRegister else { return false }
            current.didRegister = true
            return true
        }
        guard shouldRegister else { return }

        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.taskIdentifier,
            using: nil
        ) { [weak self] task in
            guard let self, let continuedTask = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.attachContinuedTask(UncheckedSendableContinuedTask(task: continuedTask))
        }
        if !registered {
            Self.logger.error("Failed to register BGContinuedProcessingTask handler for \(Self.taskIdentifier, privacy: .public)")
        }
    }

    @MainActor
    func beginSession(
        title: String,
        subtitle: String,
        onExpiration: @escaping @MainActor @Sendable () -> Void
    ) -> Session {
        registerIfNeeded()

        let sessionID = UUID()
        let expirationBridge: @Sendable () -> Void = {
            Task { @MainActor in
                onExpiration()
            }
        }

        let needsNewBackgroundRequest = state.withLock { current -> Bool in
            let wasEmpty = current.activeSessions.isEmpty
            current.activeSessions[sessionID] = SessionRegistration(
                id: sessionID,
                title: title,
                subtitle: subtitle,
                progressFraction: 0,
                onExpiration: expirationBridge
            )
            current.sessionOrder.append(sessionID)
            if wasEmpty {
                current.anySessionFailed = false
            }
            return wasEmpty
        }

        if needsNewBackgroundRequest {
            let request = BGContinuedProcessingTaskRequest(
                identifier: Self.taskIdentifier,
                title: title,
                subtitle: subtitle
            )
            request.strategy = .queue
            if BGTaskScheduler.supportedResources.contains(.gpu) {
                request.requiredResources = .gpu
            }

            var fallbackTaskID: UIBackgroundTaskIdentifier = .invalid
            var didSubmitContinuedRequest = false
            do {
                try BGTaskScheduler.shared.submit(request)
                didSubmitContinuedRequest = true
                Self.logger.info("Submitted BGContinuedProcessingTask request (\(Self.taskIdentifier, privacy: .public), gpu: \(request.requiredResources.contains(.gpu), privacy: .public))")
            } catch {
                Self.logger.error("Failed to submit BGContinuedProcessingTask request: \(error.localizedDescription, privacy: .public). Falling back to UIBackgroundTask.")
                fallbackTaskID = UIApplication.shared.beginBackgroundTask(
                    withName: "MyConverterBatchConversion"
                ) { [weak self] in
                    self?.handleFallbackExpiration()
                }
            }

            let orphanedFallbackTaskID = state.withLock { current -> UIBackgroundTaskIdentifier in
                guard !current.activeSessions.isEmpty else {
                    if didSubmitContinuedRequest {
                        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
                    }
                    return fallbackTaskID
                }
                current.hasPendingContinuedRequest = didSubmitContinuedRequest
                let previousFallback = current.fallbackBackgroundTaskID
                current.fallbackBackgroundTaskID = fallbackTaskID
                return previousFallback
            }

            if orphanedFallbackTaskID != .invalid {
                UIApplication.shared.endBackgroundTask(orphanedFallbackTaskID)
            }
        } else {
            syncContinuedTaskDisplay()
        }

        return Session(id: sessionID, manager: self)
    }

    private func handleFallbackExpiration() {
        let (expirations, fallbackTaskID) = state.withLock { current -> ([@Sendable () -> Void], UIBackgroundTaskIdentifier) in
            let handlers = current.sessionOrder.compactMap { current.activeSessions[$0]?.onExpiration }
            let taskID = current.fallbackBackgroundTaskID
            current.fallbackBackgroundTaskID = .invalid
            return (handlers, taskID)
        }

        for handler in expirations {
            handler()
        }

        if fallbackTaskID != .invalid {
            Task { @MainActor in
                UIApplication.shared.endBackgroundTask(fallbackTaskID)
            }
        }
    }

    private func attachContinuedTask(_ taskBox: UncheckedSendableContinuedTask) {
        let snapshot = state.withLock { current -> (title: String, subtitle: String, progress: Double)? in
            guard !current.activeSessions.isEmpty else {
                current.hasPendingContinuedRequest = false
                return nil
            }
            current.continuedTask = taskBox
            current.hasPendingContinuedRequest = false
            return Self.aggregatedDisplayLocked(from: current)
        }

        guard let snapshot else {
            taskBox.task.setTaskCompleted(success: true)
            return
        }

        Self.logger.info("Attached active BGContinuedProcessingTask for \(Self.taskIdentifier, privacy: .public)")
        taskBox.task.progress.totalUnitCount = 1_000
        taskBox.task.progress.completedUnitCount = Int64((min(max(snapshot.progress, 0), 1) * 1_000).rounded())
        taskBox.task.updateTitle(snapshot.title, subtitle: snapshot.subtitle)

        taskBox.task.expirationHandler = { [weak self] in
            Self.logger.warning("BGContinuedProcessingTask expired by system")
            let handlers = self?.clearContinuedTaskAndCollectExpirations(taskBox) ?? []
            for handler in handlers {
                handler()
            }
            taskBox.task.setTaskCompleted(success: false)
        }
    }

    private func clearContinuedTaskAndCollectExpirations(
        _ taskBox: UncheckedSendableContinuedTask
    ) -> [@Sendable () -> Void] {
        state.withLock { current in
            if current.continuedTask?.task === taskBox.task {
                current.continuedTask = nil
            }
            return current.sessionOrder.compactMap { current.activeSessions[$0]?.onExpiration }
        }
    }

    func updateActiveProgress(_ fraction: Double, subtitle: String? = nil) {
        let activeID = state.withLock { $0.sessionOrder.last }
        guard let activeID else { return }
        updateProgress(for: activeID, fraction: fraction, subtitle: subtitle)
    }

    fileprivate func updateProgress(
        for sessionID: UUID,
        fraction: Double,
        subtitle: String?
    ) {
        let clamped = min(max(fraction, 0), 1)
        let updateTarget = state.withLock { current -> (UncheckedSendableContinuedTask, String, String, Double, Bool)? in
            guard var session = current.activeSessions[sessionID] else { return nil }
            let previousDisplay = Self.aggregatedDisplayLocked(from: current)
            session.progressFraction = clamped
            if let subtitle {
                session.subtitle = subtitle
            }
            current.activeSessions[sessionID] = session
            guard let taskBox = current.continuedTask,
                  let nextDisplay = Self.aggregatedDisplayLocked(from: current) else {
                return nil
            }
            let textChanged = previousDisplay?.title != nextDisplay.title
                || previousDisplay?.subtitle != nextDisplay.subtitle
            return (taskBox, nextDisplay.title, nextDisplay.subtitle, nextDisplay.progress, textChanged)
        }

        guard let (taskBox, title, resolvedSubtitle, progress, textChanged) = updateTarget else { return }
        taskBox.task.progress.totalUnitCount = 1_000
        taskBox.task.progress.completedUnitCount = Int64((min(max(progress, 0), 1) * 1_000).rounded())
        if textChanged {
            taskBox.task.updateTitle(title, subtitle: resolvedSubtitle)
        }
    }

    private func syncContinuedTaskDisplay() {
        let target = state.withLock { current -> (UncheckedSendableContinuedTask, String, String, Double)? in
            guard let taskBox = current.continuedTask,
                  let display = Self.aggregatedDisplayLocked(from: current) else {
                return nil
            }
            return (taskBox, display.title, display.subtitle, display.progress)
        }

        guard let (taskBox, title, subtitle, progress) = target else { return }
        taskBox.task.progress.totalUnitCount = 1_000
        taskBox.task.progress.completedUnitCount = Int64((min(max(progress, 0), 1) * 1_000).rounded())
        taskBox.task.updateTitle(title, subtitle: subtitle)
    }

    fileprivate func endSession(id sessionID: UUID, success: Bool) {
        let cleanup = state.withLock { current -> (
            continuedTask: UncheckedSendableContinuedTask?,
            cancelPendingRequest: Bool,
            fallbackTaskID: UIBackgroundTaskIdentifier,
            overallSuccess: Bool,
            updatedDisplay: (UncheckedSendableContinuedTask, String, String, Double)?
        )? in
            guard current.activeSessions.removeValue(forKey: sessionID) != nil else { return nil }
            current.sessionOrder.removeAll { $0 == sessionID }
            if !success {
                current.anySessionFailed = true
            }

            if !current.activeSessions.isEmpty {
                let updated = current.continuedTask.flatMap { taskBox in
                    Self.aggregatedDisplayLocked(from: current).map { (taskBox, $0.title, $0.subtitle, $0.progress) }
                }
                return (nil, false, .invalid, true, updated)
            }

            let continuedTask = current.continuedTask
            let shouldCancelPending = continuedTask == nil && current.hasPendingContinuedRequest
            let fallbackTaskID = current.fallbackBackgroundTaskID
            let overallSuccess = !current.anySessionFailed
            current.continuedTask = nil
            current.hasPendingContinuedRequest = false
            current.fallbackBackgroundTaskID = .invalid
            current.anySessionFailed = false
            return (continuedTask, shouldCancelPending, fallbackTaskID, overallSuccess, nil)
        }

        guard let cleanup else { return }
        if let (taskBox, title, subtitle, progress) = cleanup.updatedDisplay {
            taskBox.task.progress.totalUnitCount = 1_000
            taskBox.task.progress.completedUnitCount = Int64((min(max(progress, 0), 1) * 1_000).rounded())
            taskBox.task.updateTitle(title, subtitle: subtitle)
            return
        }

        if let continuedTask = cleanup.continuedTask?.task {
            if cleanup.overallSuccess {
                continuedTask.progress.completedUnitCount = continuedTask.progress.totalUnitCount
            }
            continuedTask.setTaskCompleted(success: cleanup.overallSuccess)
        } else if cleanup.cancelPendingRequest {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
        }

        if cleanup.fallbackTaskID != .invalid {
            Task { @MainActor in
                UIApplication.shared.endBackgroundTask(cleanup.fallbackTaskID)
            }
        }
    }

    private static func aggregatedDisplayLocked(
        from state: ManagerState
    ) -> (title: String, subtitle: String, progress: Double)? {
        guard let latestID = state.sessionOrder.last,
              let latest = state.activeSessions[latestID] else {
            return nil
        }

        let sessions = state.sessionOrder.compactMap { state.activeSessions[$0] }
        guard !sessions.isEmpty else { return nil }
        let averageProgress = sessions.reduce(0.0) { $0 + $1.progressFraction } / Double(sessions.count)
        return (latest.title, latest.subtitle, averageProgress)
    }

    nonisolated struct Session: Sendable {
        fileprivate let id: UUID
        fileprivate let manager: IOSContinuedConversionTaskManager

        func updateProgress(_ fraction: Double, subtitle: String? = nil) {
            manager.updateProgress(for: id, fraction: fraction, subtitle: subtitle)
        }

        func end(success: Bool) {
            manager.endSession(id: id, success: success)
        }
    }
}
#endif
