#if os(iOS)
import SwiftUI

@main
struct MyConverteriPadApp: App {
    init() {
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
