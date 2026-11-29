import Foundation
import UIKit
import UniformTypeIdentifiers

@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private static let appGroupIdentifier = "group.com.deferare.MyConverter"
    private static let urlScheme = "myconverter"
    private static let importHost = "import-shared"
    private static let batchQueryItemName = "batch"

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
        guard !providers.isEmpty else {
            finishExtension()
            return
        }

        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier
        ) else {
            finishExtension()
            return
        }

        let batchID = UUID().uuidString
        let batchDirectory = containerURL
            .appending(path: "SharedImports", directoryHint: .isDirectory)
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

        guard copiedCount > 0, let openURL = makeImportTriggerURL(batchID: batchID) else {
            try? FileManager.default.removeItem(at: batchDirectory)
            finishExtension()
            return
        }

        openHostApp(with: openURL)
        try? await Task.sleep(for: .milliseconds(150))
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

        if let copied = await loadFileRepresentation(
            from: provider,
            typeIdentifier: typeIdentifier,
            index: index,
            into: batchDirectory
        ), copied {
            return true
        }

        if let copied = await loadInPlaceFileRepresentation(
            from: provider,
            typeIdentifier: typeIdentifier,
            index: index,
            into: batchDirectory
        ), copied {
            return true
        }

        return false
    }

    private func preferredTypeIdentifier(for provider: NSItemProvider) -> String? {
        for identifier in Self.preferredTypeIdentifiers where provider.hasItemConformingToTypeIdentifier(identifier) {
            return identifier
        }
        return provider.registeredTypeIdentifiers.first
    }

    private func loadFileRepresentation(
        from provider: NSItemProvider,
        typeIdentifier: String,
        index: Int,
        into batchDirectory: URL
    ) async -> Bool? {
        let suggestedName = provider.suggestedName
        return await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { sourceURL, _ in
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
                do {
                    try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                    continuation.resume(returning: true)
                } catch {
                    continuation.resume(returning: false)
                }
            }
        }
    }

    private func loadInPlaceFileRepresentation(
        from provider: NSItemProvider,
        typeIdentifier: String,
        index: Int,
        into batchDirectory: URL
    ) async -> Bool? {
        let suggestedName = provider.suggestedName
        return await withCheckedContinuation { continuation in
            provider.loadInPlaceFileRepresentation(forTypeIdentifier: typeIdentifier) { sourceURL, _, _ in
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
                let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
                defer {
                    if didStartAccess {
                        sourceURL.stopAccessingSecurityScopedResource()
                    }
                }
                do {
                    try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                    continuation.resume(returning: true)
                } catch {
                    continuation.resume(returning: false)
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
        let stemSource = suggestedName ?? sourceURL.deletingPathExtension().lastPathComponent
        let sanitizedStem = stemSource
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = sanitizedStem.isEmpty ? "shared_\(index + 1)" : sanitizedStem
        let prefix = String(format: "%03d_", index)
        let filename = "\(prefix)\(stem).\(ext)"
        return batchDirectory.appending(path: filename, directoryHint: .notDirectory)
    }

    private func makeImportTriggerURL(batchID: String) -> URL? {
        var components = URLComponents()
        components.scheme = Self.urlScheme
        components.host = Self.importHost
        components.queryItems = [
            URLQueryItem(name: Self.batchQueryItemName, value: batchID)
        ]
        return components.url
    }

    @MainActor
    private func openHostApp(with url: URL) {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
    }

    @MainActor
    private func finishExtension() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
