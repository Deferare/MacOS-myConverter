import Foundation
import UIKit
import UniformTypeIdentifiers

@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private static let preferredTypeIdentifiers: [String] = [
        UTType.movie.identifier,
        UTType.video.identifier,
        UTType.audiovisualContent.identifier,
        UTType.image.identifier,
        UTType.audio.identifier,
        UTType.fileURL.identifier,
        UTType.item.identifier
    ]

    private var didStartHandlingShare = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimating()
        view.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didStartHandlingShare else { return }
        didStartHandlingShare = true

        Task { @MainActor in
            await handleSharedItems()
        }
    }

    @MainActor
    private func handleSharedItems() async {
        guard let extensionItems = extensionContext?.inputItems as? [NSExtensionItem] else {
            finishExtension()
            return
        }

        let providers = extensionItems
            .compactMap(\.attachments)
            .flatMap { $0 }
        guard !providers.isEmpty,
              let sharedImportsRoot = SharedImportBridge.sharedImportsRootURL else {
            finishExtension()
            return
        }

        let batchID = UUID().uuidString
        let batchDirectory = sharedImportsRoot
            .appending(path: batchID, directoryHint: .isDirectory)

        do {
            try FileManager.default.createDirectory(
                at: batchDirectory,
                withIntermediateDirectories: true,
                attributes: nil
            )
        } catch {
            finishExtension()
            return
        }

        var copiedCount = 0
        for (index, provider) in providers.enumerated() {
            if await copyAttachment(provider, index: index, into: batchDirectory) {
                copiedCount += 1
            }
        }

        guard copiedCount > 0, let openURL = SharedImportBridge.makeImportTriggerURL(batchID: batchID) else {
            try? FileManager.default.removeItem(at: batchDirectory)
            finishExtension()
            return
        }

        let didOpenHostApp = await openHostApp(with: openURL)
        if !didOpenHostApp {
            try? FileManager.default.removeItem(at: batchDirectory)
        }
        finishExtension()
    }

    private func copyAttachment(
        _ provider: NSItemProvider,
        index: Int,
        into batchDirectory: URL
    ) async -> Bool {
        guard let typeIdentifier = preferredTypeIdentifier(for: provider) else {
            return false
        }

        if await copyRepresentation(
            from: provider,
            typeIdentifier: typeIdentifier,
            inPlace: false,
            index: index,
            into: batchDirectory
        ) {
            return true
        }

        return await copyRepresentation(
            from: provider,
            typeIdentifier: typeIdentifier,
            inPlace: true,
            index: index,
            into: batchDirectory
        )
    }

    private func preferredTypeIdentifier(for provider: NSItemProvider) -> String? {
        for identifier in Self.preferredTypeIdentifiers where provider.hasItemConformingToTypeIdentifier(identifier) {
            return identifier
        }
        return provider.registeredTypeIdentifiers.first
    }

    private func copyRepresentation(
        from provider: NSItemProvider,
        typeIdentifier: String,
        inPlace: Bool,
        index: Int,
        into batchDirectory: URL
    ) async -> Bool {
        let suggestedName = provider.suggestedName
        return await withCheckedContinuation { continuation in
            let copyHandler: @Sendable (URL?) -> Void = { sourceURL in
                guard let sourceURL else {
                    continuation.resume(returning: false)
                    return
                }
                let destinationURL = Self.makeDestinationURL(
                    sourceURL: sourceURL,
                    suggestedName: suggestedName,
                    typeIdentifier: typeIdentifier,
                    index: index,
                    batchDirectory: batchDirectory
                )
                let didStartAccess = inPlace ? sourceURL.startAccessingSecurityScopedResource() : false
                defer {
                    if didStartAccess {
                        sourceURL.stopAccessingSecurityScopedResource()
                    }
                }
                do {
                    if FileManager.default.fileExists(atPath: destinationURL.path(percentEncoded: false)) {
                        try? FileManager.default.removeItem(at: destinationURL)
                    }
                    try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                    continuation.resume(returning: true)
                } catch {
                    try? FileManager.default.removeItem(at: destinationURL)
                    continuation.resume(returning: false)
                }
            }

            if inPlace {
                provider.loadInPlaceFileRepresentation(forTypeIdentifier: typeIdentifier) { sourceURL, _, _ in
                    copyHandler(sourceURL)
                }
            } else {
                provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { sourceURL, _ in
                    copyHandler(sourceURL)
                }
            }
        }
    }

    private nonisolated static func makeDestinationURL(
        sourceURL: URL,
        suggestedName: String?,
        typeIdentifier: String,
        index: Int,
        batchDirectory: URL
    ) -> URL {
        let rawExt = sourceURL.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = rawExt.isEmpty
            ? (UTType(typeIdentifier)?.preferredFilenameExtension ?? "bin")
            : rawExt
        let stemSource: String
        if let rawSuggested = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawSuggested.isEmpty {
            let suggestedURL = URL(filePath: rawSuggested, directoryHint: .notDirectory)
            let suggestedExt = suggestedURL.pathExtension
            if !suggestedExt.isEmpty,
               suggestedExt.caseInsensitiveCompare(ext) == .orderedSame || UTType(filenameExtension: suggestedExt) != nil {
                stemSource = suggestedURL.deletingPathExtension().lastPathComponent
            } else {
                stemSource = rawSuggested
            }
        } else {
            stemSource = sourceURL.deletingPathExtension().lastPathComponent
        }
        let sanitizedStem = stemSource
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = sanitizedStem.isEmpty ? "shared_\(index + 1)" : sanitizedStem
        let prefix = String(format: "%03d_", index)
        let filename = "\(prefix)\(stem).\(ext)"
        return batchDirectory.appending(path: filename, directoryHint: .notDirectory)
    }

    @MainActor
    private func openHostApp(with url: URL) async -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                return await withCheckedContinuation { continuation in
                    application.open(url, options: [:]) { success in
                        continuation.resume(returning: success)
                    }
                }
            }
            responder = current.next
        }
        return false
    }

    @MainActor
    private func finishExtension() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
