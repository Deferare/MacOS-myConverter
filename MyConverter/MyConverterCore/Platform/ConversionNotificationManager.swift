import Foundation
import os
import Synchronization
import UserNotifications
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

nonisolated final class ConversionNotificationManager: Sendable {
    static let shared = ConversionNotificationManager()

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.deferare.MyConverter",
        category: "Notifications"
    )

    private let didRequestAuthorization = Mutex(false)

    private init() {}

    func requestAuthorizationIfNeeded() async {
        let shouldRequest = didRequestAuthorization.withLock { requested -> Bool in
            guard !requested else { return false }
            requested = true
            return true
        }
        guard shouldRequest else { return }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }

        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            Self.logger.error("Failed to request notification authorization: \(error.localizedDescription, privacy: .public)")
        }
    }

    @MainActor
    private static func isAppInBackground() -> Bool {
        #if os(macOS)
        return !NSApplication.shared.isActive
        #elseif os(iOS)
        return UIApplication.shared.applicationState != .active
        #else
        return false
        #endif
    }

    func postCompletionNotificationIfInBackground(
        convertedCount: Int,
        skippedCount: Int,
        errorMessage: String?
    ) async {
        let inBackground = await Self.isAppInBackground()
        guard inBackground else { return }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            break
        default:
            return
        }

        let content = UNMutableNotificationContent()
        content.sound = .default

        if convertedCount > 0 {
            content.title = String(localized: "Conversion complete.")
            if skippedCount > 0 {
                content.body = String(localized: "\(convertedCount) converted, \(skippedCount) skipped.")
            } else if convertedCount == 1 {
                content.body = String(localized: "1 file converted.")
            } else {
                content.body = String(localized: "\(convertedCount) files converted.")
            }
        } else {
            content.title = String(localized: "Conversion failed.")
            if let errorMessage, !errorMessage.isEmpty {
                content.body = errorMessage
            } else {
                content.body = String(localized: "No files were converted.")
            }
        }

        let request = UNNotificationRequest(
            identifier: "myconverter.conversion.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )

        do {
            try await center.add(request)
        } catch {
            Self.logger.error("Failed to schedule completion notification: \(error.localizedDescription, privacy: .public)")
        }
    }
}
