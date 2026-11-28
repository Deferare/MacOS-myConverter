#if os(iOS)
import Foundation
import UIKit
import UniformTypeIdentifiers

@MainActor
final class IOSOutputDestinationCoordinator: NSObject, OutputDestinationCoordinator {
    static let shared = IOSOutputDestinationCoordinator()

    private var continuation: CheckedContinuation<OutputDestinationHandle?, Never>?

    private override init() {
        super.init()
    }

    func chooseOutputDestination(
        suggestedDirectory: URL,
        outputLabel _: String,
        fileCount _: Int
    ) async -> OutputDestinationHandle? {
        guard continuation == nil else { return nil }
        guard let presenter = topViewController() else { return nil }

        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.folder],
            asCopy: false
        )
        picker.delegate = self
        picker.presentationController?.delegate = self
        picker.allowsMultipleSelection = false
        picker.directoryURL = suggestedDirectory

        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            presenter.present(picker, animated: true) { [weak self, weak presenter, weak picker] in
                guard let self, let picker else { return }
                if presenter?.presentedViewController !== picker && picker.presentingViewController == nil {
                    self.finish(with: nil)
                }
            }
        }
    }

    private func finish(with handle: OutputDestinationHandle?) {
        let pending = continuation
        continuation = nil
        pending?.resume(returning: handle)
    }

    private func topViewController() -> UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController?
            .topMostPresentedViewController
    }
}

extension IOSOutputDestinationCoordinator: UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        controller.dismiss(animated: true)
        finish(with: nil)
    }

    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        controller.dismiss(animated: true)
        let handle = urls.first.map { OutputDestinationHandle(url: $0) }
        finish(with: handle)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finish(with: nil)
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
