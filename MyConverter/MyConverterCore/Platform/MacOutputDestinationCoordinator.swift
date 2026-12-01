#if os(macOS)
import AppKit
import Foundation

@MainActor
final class MacOutputDestinationCoordinator: OutputDestinationCoordinator {
    static let shared = MacOutputDestinationCoordinator()

    private var activeRequestID: UUID?
    private weak var activePanel: NSOpenPanel?

    private init() {}

    func chooseOutputDestination(
        suggestedDirectory: URL,
        outputLabel: String,
        fileCount: Int
    ) async -> OutputDestinationHandle? {
        guard !Task.isCancelled else { return nil }
        guard activeRequestID == nil else { return nil }

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = suggestedDirectory
        panel.prompt = String(localized: "Choose Folder")
        panel.title = String(localized: "Choose Output Folder")
        panel.message = fileCount > 1
            ? String(localized: "Select the folder where converted files will be saved. Converted outputs are saved only to this folder using the original file names.")
            : String(localized: "Select the folder where the converted file will be saved. The converted file is saved to this folder using the original file name.")

        let requestID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: nil)
                    return
                }

                self.activeRequestID = requestID
                self.activePanel = panel
                panel.begin { [weak self] response in
                    if let self, self.activeRequestID == requestID {
                        self.activeRequestID = nil
                        self.activePanel = nil
                    }
                    guard response == .OK, let url = panel.url else {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: OutputDestinationHandle(url: url))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.activeRequestID == requestID else { return }
                self.activePanel?.cancel(nil)
            }
        }
    }
}
#endif
