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
        picker.presentationController?.delegate = self
        picker.allowsMultipleSelection = false
        picker.directoryURL = sanitizedSuggestedDirectory(suggestedDirectory)

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: nil)
                    return
                }

                self.continuation = continuation
                self.activePicker = picker
                presenter.present(picker, animated: true) { [weak self, weak presenter, weak picker] in
                    guard let self else { return }
                    guard let picker else {
                        self.finish(with: nil)
                        return
                    }
                    if self.activePicker === picker,
                       presenter?.presentedViewController !== picker,
                       picker.presentingViewController == nil {
                        self.finish(with: nil)
                    }
                }

                // UIKit rejects presentation synchronously (without calling completion) if the
                // presenter cannot present right now; fail fast so the coordinator never locks up.
                if picker.presentingViewController == nil && presenter.presentedViewController !== picker {
                    self.finish(with: nil)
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
        let standardized = suggestedDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let tempRoot = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
        if standardized == tempRoot || standardized.hasPrefix(tempRoot + "/") {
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
        return candidateScenes
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController?
            .topMostPresentedViewController
    }
}

extension IOSOutputDestinationCoordinator: UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        dismissPickerIfNeeded(controller) { [weak self] in
            self?.finish(with: nil)
        }
    }

    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        let handle = urls.first.map { OutputDestinationHandle(url: $0) }
        dismissPickerIfNeeded(controller) { [weak self] in
            self?.finish(with: handle)
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finish(with: nil)
    }

    private func dismissPickerIfNeeded(
        _ controller: UIDocumentPickerViewController,
        completion: @escaping @MainActor () -> Void
    ) {
        if controller.presentingViewController != nil && !controller.isBeingDismissed {
            controller.dismiss(animated: true) {
                Task { @MainActor in
                    completion()
                }
            }
        } else {
            completion()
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
