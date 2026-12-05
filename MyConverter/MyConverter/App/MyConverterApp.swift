//
//  MyConverterApp.swift
//  MyConverter
//
//  Created by JiHoon K on 2/14/26.
//

import AppIntents
import AppKit
import SwiftUI

final class MyConverterAppDelegate: NSObject, NSApplicationDelegate {
    private struct RegisteredWindowEntry {
        weak var viewModel: ContentViewModel?
        var openURLsHandler: (([URL]) -> Void)?
        var lastRegisteredAt: UInt64
    }

    @MainActor
    private static var registeredWindows: [ObjectIdentifier: RegisteredWindowEntry] = [:]

    @MainActor
    private static var registrationSequence: UInt64 = 0

    @MainActor
    private static var pendingExternalURLs: [URL] = []

    @MainActor
    static func registerWindow(
        viewModel: ContentViewModel,
        openURLsHandler: @escaping ([URL]) -> Void
    ) {
        registrationSequence &+= 1
        registeredWindows[ObjectIdentifier(viewModel)] = RegisteredWindowEntry(
            viewModel: viewModel,
            openURLsHandler: openURLsHandler,
            lastRegisteredAt: registrationSequence
        )
        pruneReleasedWindows()

        if !pendingExternalURLs.isEmpty {
            let queuedURLs = pendingExternalURLs
            pendingExternalURLs.removeAll()
            openURLsHandler(queuedURLs)
        }
    }

    @MainActor
    static func unregisterWindow(viewModel: ContentViewModel) {
        registeredWindows.removeValue(forKey: ObjectIdentifier(viewModel))
        pruneReleasedWindows()
    }

    @MainActor
    private static func pruneReleasedWindows() {
        registeredWindows = registeredWindows.filter { $0.value.viewModel != nil }
    }

    @MainActor
    private static var hasAnyActiveConversion: Bool {
        pruneReleasedWindows()
        return registeredWindows.values.contains { $0.viewModel?.isAnyConversionActive == true }
    }

    @MainActor
    private static func flushAllPendingSettingsSaves() {
        pruneReleasedWindows()
        for entry in registeredWindows.values {
            entry.viewModel?.flushPendingSettingsSaves()
        }
    }

    @MainActor
    func application(_ application: NSApplication, open urls: [URL]) {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return }

        Self.pruneReleasedWindows()
        if let targetEntry = Self.registeredWindows.values.max(by: { $0.lastRegisteredAt < $1.lastRegisteredAt }),
           let handler = targetEntry.openURLsHandler {
            application.activate()
            handler(fileURLs)
        } else {
            Self.pendingExternalURLs.append(contentsOf: fileURLs)
            application.activate()
        }
    }

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Self.hasAnyActiveConversion else {
            return .terminateNow
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Conversion in Progress")
        alert.informativeText = String(
            localized: "A media conversion is currently running. Quitting now will stop it and discard incomplete output files."
        )
        alert.addButton(withTitle: String(localized: "Continue Converting"))
        let quitButton = alert.addButton(withTitle: String(localized: "Quit Anyway"))
        quitButton.hasDestructiveAction = true

        let response = alert.runModal()
        guard response == .alertSecondButtonReturn else {
            return .terminateCancel
        }

        Self.flushAllPendingSettingsSaves()
        ProcessCommandRunner.terminateAllActiveProcesses()
        OutputPathUtilities.cleanupCurrentSessionWorkingFiles()
        OutputPathUtilities.cleanupOrphanedWorkingFiles()
        return .terminateNow
    }

    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        Self.flushAllPendingSettingsSaves()
        ProcessCommandRunner.terminateAllActiveProcesses()
        OutputPathUtilities.cleanupCurrentSessionWorkingFiles()
    }
}

@main
struct MyConverterApp: App {
    @NSApplicationDelegateAdaptor(MyConverterAppDelegate.self) private var appDelegate

    init() {
        MyConverterShortcuts.updateAppShortcutParameters()
        Task.detached(priority: .utility) {
            OutputPathUtilities.cleanupOrphanedWorkingFiles()
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
        .commands {
            ConverterCommands()
        }
    }
}
