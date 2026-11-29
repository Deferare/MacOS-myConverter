//
//  MyConverterApp.swift
//  MyConverter
//
//  Created by JiHoon K on 2/14/26.
//

import AppKit
import SwiftUI

final class MyConverterAppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        ProcessCommandRunner.terminateAllActiveProcesses()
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
