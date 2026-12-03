//
//  MyConverterApp.swift
//  MyConverter
//
//  Created by JiHoon K on 2/14/26.
//

import AppKit
import SwiftUI

final class MyConverterAppDelegate: NSObject, NSApplicationDelegate {
    private struct WeakWindowViewModel {
        weak var value: ContentViewModel?
    }

    @MainActor
    private static var registeredViewModels: [ObjectIdentifier: WeakWindowViewModel] = [:]

    @MainActor
    static func registerViewModel(_ viewModel: ContentViewModel) {
        registeredViewModels[ObjectIdentifier(viewModel)] = WeakWindowViewModel(value: viewModel)
        pruneReleasedViewModels()
    }

    @MainActor
    static func unregisterViewModel(_ viewModel: ContentViewModel) {
        registeredViewModels.removeValue(forKey: ObjectIdentifier(viewModel))
        pruneReleasedViewModels()
    }

    @MainActor
    private static func pruneReleasedViewModels() {
        registeredViewModels = registeredViewModels.filter { $0.value.value != nil }
    }

    @MainActor
    private static var hasAnyActiveConversion: Bool {
        pruneReleasedViewModels()
        return registeredViewModels.values.contains { $0.value?.isAnyConversionActive == true }
    }

    @MainActor
    private static func flushAllPendingSettingsSaves() {
        pruneReleasedViewModels()
        for entry in registeredViewModels.values {
            entry.value?.flushPendingSettingsSaves()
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
