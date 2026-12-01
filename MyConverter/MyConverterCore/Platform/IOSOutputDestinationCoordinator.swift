#if os(iOS)
import Foundation
import UIKit
import UniformTypeIdentifiers

@MainActor
final class IOSOutputDestinationCoordinator: NSObject, OutputDestinationCoordinator {
    static let shared = IOSOutputDestinationCoordinator()

    private var continuation: CheckedContinuation<OutputDestinationHandle?, Never>?
    private weak var activePicker: UIDocumentPickerViewController?
    private weak var activeAlert: UIAlertController?
    private var activeSuggestedDirectory: URL?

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

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: nil)
                    return
                }

                self.continuation = continuation
                self.activeSuggestedDirectory = suggestedDirectory
                self.presentPicker(
                    on: presenter,
                    suggestedDirectory: suggestedDirectory
                )
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelActivePresentation()
            }
        }
    }

    private func presentPicker(
        on presenter: UIViewController,
        suggestedDirectory: URL
    ) {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.folder]
        )
        picker.delegate = self
        picker.allowsMultipleSelection = false
        if let directoryURL = sanitizedSuggestedDirectory(suggestedDirectory) {
            picker.directoryURL = directoryURL
        }

        activePicker = picker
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

    private func finish(with handle: OutputDestinationHandle?) {
        let pending = continuation
        continuation = nil
        activePicker = nil
        activeAlert = nil
        activeSuggestedDirectory = nil
        pending?.resume(returning: handle)
    }

    private func cancelActivePresentation() {
        let picker = activePicker
        let alert = activeAlert
        finish(with: nil)
        if let alert,
           alert.presentingViewController != nil,
           !alert.isBeingDismissed {
            alert.dismiss(animated: true)
        }
        if let picker,
           picker.presentingViewController != nil,
           !picker.isBeingDismissed {
            picker.dismiss(animated: true)
        }
    }

    private func isSelectableDirectory(_ url: URL) -> Bool {
        let didStartAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
           let isDirectory = values.isDirectory {
            return isDirectory && values.isPackage != true
        }

        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(
            atPath: url.path(percentEncoded: false),
            isDirectory: &isDirectory
        ) {
            return isDirectory.boolValue
        }

        return url.hasDirectoryPath
    }

    private func presentInvalidSelectionAlert(afterDismissing controller: UIDocumentPickerViewController) {
        let showAlert: () -> Void = { [weak self] in
            guard let self, self.continuation != nil else { return }
            guard let presenter = self.topViewController(),
                  presenter.presentedViewController == nil,
                  !presenter.isBeingDismissed else {
                self.finish(with: nil)
                return
            }

            let alert = UIAlertController(
                title: String(localized: "Select a Folder"),
                message: String(
                    localized: "Files cannot be selected as an output destination. Open a folder and tap Open to choose where converted files are saved."
                ),
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(
                title: String(localized: "Choose Again"),
                style: .default
            ) { [weak self] _ in
                guard let self, self.continuation != nil else { return }
                self.activeAlert = nil
                guard let retryPresenter = self.topViewController(),
                      let suggestedDirectory = self.activeSuggestedDirectory else {
                    self.finish(with: nil)
                    return
                }
                self.presentPicker(
                    on: retryPresenter,
                    suggestedDirectory: suggestedDirectory
                )
            })
            alert.addAction(UIAlertAction(
                title: String(localized: "Cancel"),
                style: .cancel
            ) { [weak self] _ in
                self?.finish(with: nil)
            })

            self.activeAlert = alert
            presenter.present(alert, animated: true)
        }

        if let transitionCoordinator = controller.transitionCoordinator {
            transitionCoordinator.animate(alongsideTransition: nil) { _ in
                showAlert()
            }
        } else if controller.presentingViewController != nil && !controller.isBeingDismissed {
            controller.dismiss(animated: true, completion: showAlert)
        } else {
            DispatchQueue.main.async(execute: showAlert)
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
        guard let url = urls.first else {
            finish(with: nil)
            dismissPickerIfNeeded(controller)
            return
        }

        guard isSelectableDirectory(url) else {
            activePicker = nil
            presentInvalidSelectionAlert(afterDismissing: controller)
            return
        }

        finish(with: OutputDestinationHandle(url: url))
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
