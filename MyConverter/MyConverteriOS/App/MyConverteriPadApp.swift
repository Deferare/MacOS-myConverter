#if os(iOS)
import SwiftUI

@main
struct MyConverteriPadApp: App {
    init() {
        IOSContinuedConversionTaskManager.shared.registerIfNeeded()
        Task.detached(priority: .utility) {
            OutputPathUtilities.cleanupOrphanedWorkingFiles()
            ContentViewModel.cleanupOrphanedTemporaryImports()
        }
    }

    var body: some Scene {
        WindowGroup {
            IOSRootView()
        }
    }
}
#endif
