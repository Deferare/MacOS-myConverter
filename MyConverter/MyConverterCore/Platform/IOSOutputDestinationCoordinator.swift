#if os(iOS)
import Foundation
import UIKit
import UniformTypeIdentifiers

@MainActor
final class IOSOutputDestinationCoordinator: NSObject, OutputDestinationCoordinator {
    static let shared = IOSOutputDestinationCoordinator()

    private var continuation: CheckedContinuation<OutputDestinationHandle?, Never>?
    private weak var activePicker: UIDocumentPickerViewController?

    private override init() {
        super.init()
    }

    func chooseOutputDestination(
        suggestedDirectory: URL,
        outputLabel _: String,
        fileCount _: Int
    ) async -> OutputDestinationHandle? {
        guard !Task.isCancelled else { return nil }
        guard continuation == nil else { return nil }
        guard let presenter = topViewController(),
              presenter.presentedViewController == nil,
              !presenter.isBeingDismissed,
              !presenter.isBeingPresented else {
            return nil
        }

        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.folder],
            asCopy: false
        )
        picker.delegate = self
        picker.allowsMultipleSelection = false
        if let directoryURL = sanitizedSuggestedDirectory(suggestedDirectory) {
            picker.directoryURL = directoryURL
        }

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: nil)
                    return
                }

                self.continuation = continuation
                self.activePicker = picker
                presenter.present(picker, animated: true) { [weak self, weak picker] in
                    guard let self else { return }
                    guard let picker else {
                        self.finish(with: nil)
                        return
                    }
                    // Only fail if presentation actually failed to attach after completion.
                    if self.activePicker === picker,
                       picker.presentingViewController == nil,
                       picker.view.window == nil {
                        self.finish(with: nil)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelActivePresentation()
            }
        }
    }

    private func finish(with handle: OutputDestinationHandle?) {
        let pending = continuation
        continuation = nil
        activePicker = nil
        pending?.resume(returning: handle)
    }

    private func cancelActivePresentation() {
        let picker = activePicker
        finish(with: nil)
        if let picker,
           picker.presentingViewController != nil,
           !picker.isBeingDismissed {
            picker.dismiss(animated: true)
        }
    }

    private func sanitizedSuggestedDirectory(_ suggestedDirectory: URL) -> URL? {
        let standardized = suggestedDirectory.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        let tempRoot = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path(percentEncoded: false)
        if standardized == tempRoot || standardized.hasPrefix(tempRoot + "/") {
            return nil
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: suggestedDirectory.path(percentEncoded: false), isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return nil
        }
        return suggestedDirectory
    }

    private func topViewController() -> UIViewController? {
        let windowScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let preferredScenes = windowScenes.filter { $0.activationState == .foregroundActive }
        let candidateScenes = preferredScenes.isEmpty
            ? windowScenes.filter { $0.activationState == .foregroundInactive }
            : preferredScenes
        let windows = candidateScenes.flatMap(\.windows)
        let targetWindow = windows.first(where: \.isKeyWindow)
            ?? windows.first(where: { !$0.isHidden && $0.rootViewController != nil })
        return targetWindow?
            .rootViewController?
            .topMostPresentedViewController
    }
}

extension IOSOutputDestinationCoordinator: UIDocumentPickerDelegate {
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish(with: nil)
        dismissPickerIfNeeded(controller)
    }

    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        let handle = urls.first.map { OutputDestinationHandle(url: $0) }
        finish(with: handle)
        dismissPickerIfNeeded(controller)
    }

    private func dismissPickerIfNeeded(_ controller: UIDocumentPickerViewController) {
        if controller.presentingViewController != nil && !controller.isBeingDismissed {
            controller.dismiss(animated: true)
        }
    }
}

private extension UIViewController {
    var topMostPresentedViewController: UIViewController {
        if let presentedViewController {
            return presentedViewController.topMostPresentedViewController
        }
        return self
    }
}
#endif
