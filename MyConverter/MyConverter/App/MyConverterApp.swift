//
//  MyConverterApp.swift
//  MyConverter
//
//  Created by JiHoon K on 2/14/26.
//

import AppKit
import SwiftUI

final class MyConverterAppDelegate: NSObject, NSApplicationDelegate {
    @MainActor
    static var isConversionActiveProvider: (@MainActor () -> Bool)?
    @MainActor
    static var flushPendingSettingsHandler: (@MainActor () -> Void)?

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Self.isConversionActiveProvider?() == true else {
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

        Self.flushPendingSettingsHandler?()
        ProcessCommandRunner.terminateAllActiveProcesses()
        OutputPathUtilities.cleanupCurrentSessionWorkingFiles()
        OutputPathUtilities.cleanupOrphanedWorkingFiles()
        return .terminateNow
    }

    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        Self.flushPendingSettingsHandler?()
        ProcessCommandRunner.terminateAllActiveProcesses()
        OutputPathUtilities.cleanupCurrentSessionWorkingFiles()
    }
}

@main
struct MyConverterApp: App {
    @NSApplicationDelegateAdaptor(MyConverterAppDelegate.self) private var appDelegate

    init() {
        Task.detached(priority: .utility) {
            OutputPathUtilities.cleanupOrphanedWorkingFiles()
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
