//
//  MyConverterApp.swift
//  MyConverter
//
//  Created by JiHoon K on 2/14/26.
//

import SwiftUI

@main
struct MyConverterApp: App {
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
