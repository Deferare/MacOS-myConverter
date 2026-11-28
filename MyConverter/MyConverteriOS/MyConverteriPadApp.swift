#if os(iOS)
import SwiftUI

@main
struct MyConverteriPadApp: App {
    init() {
        ContentViewModel.cleanupOrphanedTemporaryImports()
    }

    var body: some Scene {
        WindowGroup {
            IOSRootView()
        }
    }
}
#endif
