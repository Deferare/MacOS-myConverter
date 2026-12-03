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
            let hasActiveBackgroundProtection = current.continuedTask != nil
                || current.hasPendingContinuedRequest
                || current.fallbackBackgroundTaskID != .invalid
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
            return wasEmpty || !hasActiveBackgroundProtection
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
                let fallbackTaskIDBox = Mutex<UIBackgroundTaskIdentifier>(.invalid)
                fallbackTaskID = UIApplication.shared.beginBackgroundTask(
                    withName: "MyConverterBatchConversion"
                ) { [weak self] in
                    let boxedTaskID = fallbackTaskIDBox.withLock { current -> UIBackgroundTaskIdentifier in
                        let existing = current
                        current = .invalid
                        return existing
                    }
                    self?.handleFallbackExpiration(boxedTaskID: boxedTaskID)
                }
                fallbackTaskIDBox.withLock { $0 = fallbackTaskID }
            }

            let orphanedFallbackTaskID = state.withLock { current -> UIBackgroundTaskIdentifier in
                guard !current.activeSessions.isEmpty else {
                    if didSubmitContinuedRequest {
                        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
                    }
                    return fallbackTaskID
                }
                if didSubmitContinuedRequest && current.continuedTask == nil {
                    current.hasPendingContinuedRequest = true
                }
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

    private func handleFallbackExpiration(boxedTaskID: UIBackgroundTaskIdentifier = .invalid) {
        let (expirations, fallbackTaskID) = state.withLock { current -> ([@Sendable () -> Void], UIBackgroundTaskIdentifier) in
            let handlers = current.sessionOrder.compactMap { current.activeSessions[$0]?.onExpiration }
            let taskID = current.fallbackBackgroundTaskID != .invalid ? current.fallbackBackgroundTaskID : boxedTaskID
            current.fallbackBackgroundTaskID = .invalid
            return (handlers, taskID)
        }

        for handler in expirations {
            handler()
        }

        if fallbackTaskID != .invalid {
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    UIApplication.shared.endBackgroundTask(fallbackTaskID)
                }
            } else {
                DispatchQueue.main.async {
                    UIApplication.shared.endBackgroundTask(fallbackTaskID)
                }
            }
        }
    }

    private func attachContinuedTask(_ taskBox: UncheckedSendableContinuedTask) {
        let initialSnapshot = state.withLock { current -> (title: String, subtitle: String, progress: Double)? in
            guard !current.activeSessions.isEmpty else {
                current.hasPendingContinuedRequest = false
                return nil
            }
            return Self.aggregatedDisplayLocked(from: current)
        }

        guard let initialSnapshot else {
            taskBox.task.setTaskCompleted(success: true)
            return
        }

        Self.logger.info("Attached active BGContinuedProcessingTask for \(Self.taskIdentifier, privacy: .public)")
        taskBox.task.progress.totalUnitCount = 1_000
        taskBox.task.progress.completedUnitCount = Self.completedProgressUnits(for: initialSnapshot.progress)
        taskBox.task.updateTitle(initialSnapshot.title, subtitle: initialSnapshot.subtitle)
        let expiredBeforePublish = Mutex(false)
        taskBox.task.expirationHandler = { [weak self] in
            Self.logger.warning("BGContinuedProcessingTask expired by system")
            expiredBeforePublish.withLock { $0 = true }
            let result = self?.clearContinuedTaskAndCollectExpirations(taskBox)
            for handler in result?.handlers ?? [] {
                handler()
            }
            if result?.didOwnTask == true {
                taskBox.task.setTaskCompleted(success: false)
            }
        }

        let publishResult = state.withLock { current -> (snapshot: (title: String, subtitle: String, progress: Double)?, didExpire: Bool) in
            if expiredBeforePublish.withLock({ $0 }) {
                current.hasPendingContinuedRequest = false
                return (nil, true)
            }
            guard !current.activeSessions.isEmpty else {
                current.hasPendingContinuedRequest = false
                return (nil, false)
            }
            current.continuedTask = taskBox
            current.hasPendingContinuedRequest = false
            return (Self.aggregatedDisplayLocked(from: current), false)
        }

        if publishResult.didExpire {
            taskBox.task.setTaskCompleted(success: false)
            return
        }
        guard let published = publishResult.snapshot else {
            taskBox.task.setTaskCompleted(success: true)
            return
        }
        taskBox.task.progress.completedUnitCount = Self.completedProgressUnits(for: published.progress)
        if published.title != initialSnapshot.title || published.subtitle != initialSnapshot.subtitle {
            taskBox.task.updateTitle(published.title, subtitle: published.subtitle)
        }
    }

    private func clearContinuedTaskAndCollectExpirations(
        _ taskBox: UncheckedSendableContinuedTask
    ) -> (didOwnTask: Bool, handlers: [@Sendable () -> Void]) {
        state.withLock { current in
            let didOwnTask: Bool
            if current.continuedTask?.task === taskBox.task {
                current.continuedTask = nil
                didOwnTask = true
            } else {
                didOwnTask = false
            }
            let handlers = current.sessionOrder.compactMap { current.activeSessions[$0]?.onExpiration }
            return (didOwnTask, handlers)
        }
    }

    func updateActiveProgress(_ fraction: Double, subtitle: String? = nil) {
        let activeID = state.withLock { $0.sessionOrder.last }
        guard let activeID else { return }
        updateProgress(for: activeID, fraction: fraction, subtitle: subtitle)
    }

    private static func completedProgressUnits(for fraction: Double) -> Int64 {
        guard fraction.isFinite else { return 0 }
        return Int64((min(max(fraction, 0), 1) * 1_000).rounded())
    }

    fileprivate func updateProgress(
        for sessionID: UUID,
        fraction: Double,
        subtitle: String?
    ) {
        guard fraction.isFinite else { return }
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
        taskBox.task.progress.completedUnitCount = Self.completedProgressUnits(for: progress)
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
        taskBox.task.progress.completedUnitCount = Self.completedProgressUnits(for: progress)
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
            taskBox.task.progress.completedUnitCount = Self.completedProgressUnits(for: progress)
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
