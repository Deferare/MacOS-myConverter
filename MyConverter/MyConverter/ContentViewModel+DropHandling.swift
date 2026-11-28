#if os(macOS)
import AppKit
#endif
import Foundation
import UniformTypeIdentifiers

extension ContentViewModel {
    func handleMediaDrop(
        providers: [NSItemProvider],
        accept: @escaping (URL) -> Bool,
        applySelection: @escaping @MainActor ([URL]) -> Void
    ) -> Bool {
        handleDroppedFiles(providers: providers, accept: accept, onResolvedURLs: applySelection)
    }

    func handleDroppedFiles(
        providers: [NSItemProvider],
        accept: @escaping (URL) -> Bool,
        onResolvedURLs: @escaping @MainActor ([URL]) -> Void
    ) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else {
            return false
        }

        let group = DispatchGroup()
        let lock = NSLock()
        let resolvedStorage = ResolvedDropURLStorage(count: fileProviders.count)

        for (index, provider) in fileProviders.enumerated() {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }

                let finalURL: URL?
                if let data = item as? Data {
                    finalURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    finalURL = url
                } else {
                    finalURL = nil
                }

                guard let finalURL else { return }

                lock.lock()
                resolvedStorage.urls[index] = finalURL
                lock.unlock()
            }
        }

        group.notify(queue: .main) {
            let orderedURLs = resolvedStorage.urls.compactMap { $0 }
            let accepted = ContentViewModelSupport.uniqueStandardizedURLs(orderedURLs)
                .filter(accept)
            guard !accepted.isEmpty else { return }

            onResolvedURLs(accepted)
        }

        return true
    }
}

private final class ResolvedDropURLStorage: @unchecked Sendable {
    nonisolated(unsafe) var urls: [URL?]

    nonisolated init(count: Int) {
        self.urls = Array(repeating: nil, count: count)
    }
}

extension ContentViewModel.MediaKind {
    func handleDrop(
        providers: [NSItemProvider],
        in viewModel: ContentViewModel
    ) -> Bool {
        guard !isConverting(in: viewModel) else { return false }
        return viewModel.handleMediaDrop(
            providers: providers,
            accept: acceptsInput(_:),
            applySelection: { [weak viewModel] urls in
                guard let viewModel, !self.isConverting(in: viewModel) else { return }
                self.applyImportedSources(urls, in: viewModel)
            }
        )
    }
}
