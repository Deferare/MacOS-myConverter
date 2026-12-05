import Foundation
import Synchronization
import UIKit
import UniformTypeIdentifiers

@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private static let preferredFileRepresentationTypeIdentifiers: [String] = [
        UTType.movie.identifier,
        UTType.video.identifier,
        UTType.audiovisualContent.identifier,
        UTType.image.identifier,
        UTType.audio.identifier,
        UTType.folder.identifier
    ]

    private static let nonFilePayloadTypeIdentifiers: Set<String> = [
        UTType.fileURL.identifier,
        UTType.url.identifier,
        UTType.plainText.identifier,
        UTType.utf8PlainText.identifier,
        UTType.text.identifier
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

        Task.detached(priority: .utility) {
            SharedImportBridge.cleanupOrphanedSharedBatches(in: sharedImportsRoot)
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

        struct SendableProviderBox: @unchecked Sendable {
            let provider: NSItemProvider
        }
        let providerBoxes = providers.map(SendableProviderBox.init)
        let maxConcurrentCopies = min(4, providerBoxes.count)
        let copiedCount = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
            var nextIndex = 0
            var succeeded = 0

            while nextIndex < maxConcurrentCopies {
                let itemIndex = nextIndex
                let providerBox = providerBoxes[itemIndex]
                nextIndex += 1
                group.addTask {
                    await self.copyAttachment(providerBox.provider, index: itemIndex, into: batchDirectory)
                }
            }

            for await didCopy in group {
                if didCopy {
                    succeeded += 1
                }
                if nextIndex < providerBoxes.count {
                    let itemIndex = nextIndex
                    let providerBox = providerBoxes[itemIndex]
                    nextIndex += 1
                    group.addTask {
                        await self.copyAttachment(providerBox.provider, index: itemIndex, into: batchDirectory)
                    }
                }
            }

            return succeeded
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
        let candidateIdentifiers = candidateFileRepresentationIdentifiers(for: provider)
        for typeIdentifier in candidateIdentifiers {
            if await copyRepresentation(
                from: provider,
                typeIdentifier: typeIdentifier,
                inPlace: true,
                index: index,
                into: batchDirectory
            ) {
                return true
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
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
           await copyFileURLItem(from: provider, index: index, into: batchDirectory) {
            return true
        }

        return false
    }

    private func candidateFileRepresentationIdentifiers(for provider: NSItemProvider) -> [String] {
        var candidates: [String] = []
        var seen: Set<String> = []

        func appendCandidate(_ identifier: String) {
            guard !Self.nonFilePayloadTypeIdentifiers.contains(identifier),
                  identifier != UTType.item.identifier,
                  seen.insert(identifier).inserted else {
                return
            }
            candidates.append(identifier)
        }

        for identifier in Self.preferredFileRepresentationTypeIdentifiers
        where provider.hasItemConformingToTypeIdentifier(identifier) {
            appendCandidate(identifier)
        }

        // Preserve concrete registered file types (including dynamic UTTypes for .mkv, .webm, .opus, etc.)
        // without falling into `public.file-url`, which writes a URL-string text file via loadFileRepresentation.
        for identifier in provider.registeredTypeIdentifiers {
            appendCandidate(identifier)
        }

        return candidates
    }

    private func copyRepresentation(
        from provider: NSItemProvider,
        typeIdentifier: String,
        inPlace: Bool,
        index: Int,
        into batchDirectory: URL
    ) async -> Bool {
        let suggestedName = provider.suggestedName
        let didResume = Mutex(false)
        return await withCheckedContinuation { continuation in
            let resumeOnce: @Sendable (Bool) -> Void = { value in
                let shouldResume = didResume.withLock { current -> Bool in
                    guard !current else { return false }
                    current = true
                    return true
                }
                if shouldResume {
                    continuation.resume(returning: value)
                }
            }
            let copyHandler: @Sendable (URL?) -> Void = { sourceURL in
                guard let sourceURL, sourceURL.isFileURL else {
                    resumeOnce(false)
                    return
                }
                let copied = Self.copySourceURL(
                    sourceURL,
                    suggestedName: suggestedName,
                    typeIdentifier: typeIdentifier,
                    needsSecurityScope: inPlace,
                    index: index,
                    batchDirectory: batchDirectory
                )
                resumeOnce(copied)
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

    private func copyFileURLItem(
        from provider: NSItemProvider,
        index: Int,
        into batchDirectory: URL
    ) async -> Bool {
        let suggestedName = provider.suggestedName
        let didResume = Mutex(false)
        return await withCheckedContinuation { continuation in
            let resumeOnce: @Sendable (Bool) -> Void = { value in
                let shouldResume = didResume.withLock { current -> Bool in
                    guard !current else { return false }
                    current = true
                    return true
                }
                if shouldResume {
                    continuation.resume(returning: value)
                }
            }
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL?
                if let url = item as? URL {
                    resolvedURL = url
                } else if let nsURL = item as? NSURL {
                    resolvedURL = nsURL as URL
                } else if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let string = item as? String {
                    resolvedURL = URL(string: string)
                } else {
                    resolvedURL = nil
                }

                guard let sourceURL = resolvedURL, sourceURL.isFileURL else {
                    resumeOnce(false)
                    return
                }

                let copied = Self.copySourceURL(
                    sourceURL,
                    suggestedName: suggestedName,
                    typeIdentifier: UTType.fileURL.identifier,
                    needsSecurityScope: true,
                    index: index,
                    batchDirectory: batchDirectory
                )
                resumeOnce(copied)
            }
        }
    }

    private nonisolated static func copySourceURL(
        _ sourceURL: URL,
        suggestedName: String?,
        typeIdentifier: String,
        needsSecurityScope: Bool,
        index: Int,
        batchDirectory: URL
    ) -> Bool {
        let didStartAccess = needsSecurityScope ? sourceURL.startAccessingSecurityScopedResource() : false
        defer {
            if didStartAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }
        let destinationURL = makeDestinationURL(
            sourceURL: sourceURL,
            suggestedName: suggestedName,
            typeIdentifier: typeIdentifier,
            index: index,
            batchDirectory: batchDirectory
        )
        do {
            if FileManager.default.fileExists(atPath: destinationURL.path(percentEncoded: false)) {
                try? FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            return true
        } catch {
            try? FileManager.default.removeItem(at: destinationURL)
            return false
        }
    }

    private nonisolated static let maximumFilenameComponentBytes = 200

    private nonisolated static func makeDestinationURL(
        sourceURL: URL,
        suggestedName: String?,
        typeIdentifier: String,
        index: Int,
        batchDirectory: URL
    ) -> URL {
        let resourceValues = try? sourceURL.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        let isPackage = resourceValues?.isPackage == true
        let isDirectory = (resourceValues?.isDirectory ?? sourceURL.hasDirectoryPath) && !isPackage
        let prefix = String(format: "%06d_", index)

        if isDirectory {
            let folderSource: String
            if let rawSuggested = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawSuggested.isEmpty {
                folderSource = URL(filePath: rawSuggested, directoryHint: .isDirectory).lastPathComponent
            } else {
                folderSource = sourceURL.lastPathComponent
            }
            let sanitizedFolder = folderSource
                .replacing("/", with: "_")
                .replacing(":", with: "_")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let baseFolder = (sanitizedFolder.isEmpty || sanitizedFolder == "." || sanitizedFolder == "..")
                ? "shared_\(index + 1)"
                : sanitizedFolder
            let maxFolderBytes = max(32, maximumFilenameComponentBytes - prefix.utf8.count)
            let boundedFolder = boundedUTF8Stem(baseFolder, maxBytes: maxFolderBytes)
            return batchDirectory.appending(path: "\(prefix)\(boundedFolder)", directoryHint: .isDirectory)
        }

        let rawExt = sourceURL.pathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacing("/", with: "_")
            .replacing(":", with: "_")
        let fallbackExt = UTType(typeIdentifier)?.preferredFilenameExtension ?? "bin"
        let ext = (rawExt.isEmpty || rawExt.utf8.count > 32) ? fallbackExt : rawExt
        let stemSource: String
        if let rawSuggested = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawSuggested.isEmpty {
            let suggestedURL = URL(filePath: rawSuggested, directoryHint: .notDirectory)
            let suggestedExt = suggestedURL.pathExtension
            if !suggestedExt.isEmpty,
               suggestedExt.caseInsensitiveCompare(ext) == .orderedSame
                || (UTType(filenameExtension: suggestedExt)?.isDeclared == true) {
                stemSource = suggestedURL.deletingPathExtension().lastPathComponent
            } else {
                stemSource = rawSuggested
            }
        } else {
            stemSource = sourceURL.deletingPathExtension().lastPathComponent
        }
        let sanitizedStem = stemSource
            .replacing("/", with: "_")
            .replacing(":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = (sanitizedStem.isEmpty || sanitizedStem == "." || sanitizedStem == "..")
            ? "shared_\(index + 1)"
            : sanitizedStem
        let reservedBytes = prefix.utf8.count + ext.utf8.count + 1
        let maxStemBytes = max(32, maximumFilenameComponentBytes - reservedBytes)
        let boundedStem = boundedUTF8Stem(stem, maxBytes: maxStemBytes)
        let filename = "\(prefix)\(boundedStem).\(ext)"
        return batchDirectory.appending(path: filename, directoryHint: .notDirectory)
    }

    private nonisolated static func boundedUTF8Stem(_ stem: String, maxBytes: Int) -> String {
        guard stem.utf8.count > maxBytes else { return stem }

        var hash: UInt64 = 14_695_981_039_346_656_037
        let prime: UInt64 = 1_099_511_628_211
        for byte in stem.utf8 {
            hash ^= UInt64(byte)
            hash &*= prime
        }
        let suffix = "-\(String(hash, radix: 16, uppercase: false))"
        let prefixBudget = max(16, maxBytes - suffix.utf8.count)

        var utf8Count = 0
        var endIndex = stem.startIndex
        for character in stem {
            let charBytes = String(character).utf8.count
            if utf8Count + charBytes > prefixBudget {
                break
            }
            utf8Count += charBytes
            endIndex = stem.index(after: endIndex)
        }
        return "\(stem[..<endIndex])\(suffix)"
    }

    @MainActor
    private func openHostApp(with url: URL) async -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                return await application.open(url)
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
