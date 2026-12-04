#if os(iOS)
import AppIntents
import SwiftUI

@main
struct MyConverteriPadApp: App {
    init() {
        MyConverterShortcuts.updateAppShortcutParameters()
        IOSContinuedConversionTaskManager.shared.registerIfNeeded()
        Task.detached(priority: .utility) {
            OutputPathUtilities.cleanupOrphanedWorkingFiles()
            ContentViewModel.cleanupOrphanedTemporaryImports()
            SharedImportBridge.cleanupOrphanedSharedBatches()
        }
    }

    var body: some Scene {
        WindowGroup {
            IOSRootView()
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
        .commands {
            ConverterCommands()
        }
    }
}
#endif
