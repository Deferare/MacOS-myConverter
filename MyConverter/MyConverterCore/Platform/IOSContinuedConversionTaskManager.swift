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

    private nonisolated struct ActiveRegistration: Sendable {
        let id: UUID
        let title: String
        var subtitle: String
        var progressFraction: Double
        var continuedTask: UncheckedSendableContinuedTask?
        var fallbackBackgroundTaskID: UIBackgroundTaskIdentifier
        var onExpiration: @Sendable () -> Void
    }

    private nonisolated struct ManagerState: Sendable {
        var didRegister = false
        var active: ActiveRegistration?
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
        do {
            try BGTaskScheduler.shared.submit(request)
            Self.logger.info("Submitted BGContinuedProcessingTask request (\(Self.taskIdentifier, privacy: .public), gpu: \(request.requiredResources.contains(.gpu), privacy: .public))")
        } catch {
            Self.logger.error("Failed to submit BGContinuedProcessingTask request: \(error.localizedDescription, privacy: .public). Falling back to UIBackgroundTask.")
            fallbackTaskID = UIApplication.shared.beginBackgroundTask(
                withName: "MyConverterBatchConversion"
            ) { [weak self] in
                expirationBridge()
                self?.endFallbackTask(for: sessionID)
            }
        }

        state.withLock { current in
            current.active = ActiveRegistration(
                id: sessionID,
                title: title,
                subtitle: subtitle,
                progressFraction: 0,
                continuedTask: nil,
                fallbackBackgroundTaskID: fallbackTaskID,
                onExpiration: expirationBridge
            )
        }

        return Session(id: sessionID, manager: self)
    }

    private func attachContinuedTask(_ taskBox: UncheckedSendableContinuedTask) {
        let snapshot = state.withLock { current -> (title: String, subtitle: String, progress: Double, expiration: @Sendable () -> Void)? in
            guard var active = current.active else { return nil }
            active.continuedTask = taskBox
            current.active = active
            return (active.title, active.subtitle, active.progressFraction, active.onExpiration)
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
            snapshot.expiration()
            self?.clearContinuedTask(taskBox)
            taskBox.task.setTaskCompleted(success: false)
        }
    }

    private func clearContinuedTask(_ taskBox: UncheckedSendableContinuedTask) {
        state.withLock { current in
            if current.active?.continuedTask?.task === taskBox.task {
                current.active?.continuedTask = nil
            }
        }
    }

    func updateActiveProgress(_ fraction: Double, subtitle: String? = nil) {
        let activeID = state.withLock { $0.active?.id }
        guard let activeID else { return }
        updateProgress(for: activeID, fraction: fraction, subtitle: subtitle)
    }

    fileprivate func updateProgress(
        for sessionID: UUID,
        fraction: Double,
        subtitle: String?
    ) {
        let clamped = min(max(fraction, 0), 1)
        let updateTarget = state.withLock { current -> (UncheckedSendableContinuedTask, String, String, Bool)? in
            guard var active = current.active, active.id == sessionID else { return nil }
            let previousSubtitle = active.subtitle
            active.progressFraction = clamped
            if let subtitle {
                active.subtitle = subtitle
            }
            let subtitleChanged = active.subtitle != previousSubtitle
            current.active = active
            guard let taskBox = active.continuedTask else { return nil }
            return (taskBox, active.title, active.subtitle, subtitleChanged)
        }

        guard let (taskBox, title, resolvedSubtitle, subtitleChanged) = updateTarget else { return }
        taskBox.task.progress.totalUnitCount = 1_000
        taskBox.task.progress.completedUnitCount = Int64((clamped * 1_000).rounded())
        if subtitleChanged {
            taskBox.task.updateTitle(title, subtitle: resolvedSubtitle)
        }
    }

    fileprivate func endSession(id sessionID: UUID, success: Bool) {
        let ended = state.withLock { current -> (UncheckedSendableContinuedTask?, UIBackgroundTaskIdentifier)? in
            guard let active = current.active, active.id == sessionID else { return nil }
            current.active = nil
            return (active.continuedTask, active.fallbackBackgroundTaskID)
        }

        guard let (continuedTaskBox, fallbackTaskID) = ended else { return }
        if let continuedTask = continuedTaskBox?.task {
            if success {
                continuedTask.progress.completedUnitCount = continuedTask.progress.totalUnitCount
            }
            continuedTask.setTaskCompleted(success: success)
        }
        if fallbackTaskID != .invalid {
            Task { @MainActor in
                UIApplication.shared.endBackgroundTask(fallbackTaskID)
            }
        }
    }

    private func endFallbackTask(for sessionID: UUID) {
        let fallbackTaskID = state.withLock { current -> UIBackgroundTaskIdentifier in
            guard var active = current.active, active.id == sessionID else { return .invalid }
            let taskID = active.fallbackBackgroundTaskID
            active.fallbackBackgroundTaskID = .invalid
            current.active = active
            return taskID
        }

        if fallbackTaskID != .invalid {
            Task { @MainActor in
                UIApplication.shared.endBackgroundTask(fallbackTaskID)
            }
        }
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
