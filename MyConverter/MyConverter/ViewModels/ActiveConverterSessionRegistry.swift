import Foundation

@MainActor
final class ActiveConverterSessionRegistry {
    struct Entry {
        weak var viewModel: ContentViewModel?
        var selectedTab: ConverterTab
        var selectTab: (ConverterTab) -> Void
        var importURLs: ([URL]) -> Void
        var startConversion: (ContentViewModel.MediaKind) -> Void
        var cancelConversion: (ContentViewModel.MediaKind) -> Void
        var lastActivatedAt: UInt64
    }

    static let shared = ActiveConverterSessionRegistry()

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var sequence: UInt64 = 0
    private var pendingRequestedTab: ConverterTab?
    private var pendingImportedURLs: [URL] = []

    private init() {}

    func register(
        viewModel: ContentViewModel,
        selectedTab: ConverterTab,
        selectTab: @escaping (ConverterTab) -> Void,
        importURLs: @escaping ([URL]) -> Void,
        startConversion: @escaping (ContentViewModel.MediaKind) -> Void,
        cancelConversion: @escaping (ContentViewModel.MediaKind) -> Void
    ) {
        sequence &+= 1
        var effectiveTab = selectedTab
        if let pendingTab = pendingRequestedTab {
            pendingRequestedTab = nil
            effectiveTab = pendingTab
            selectTab(pendingTab)
        }
        entries[ObjectIdentifier(viewModel)] = Entry(
            viewModel: viewModel,
            selectedTab: effectiveTab,
            selectTab: selectTab,
            importURLs: importURLs,
            startConversion: startConversion,
            cancelConversion: cancelConversion,
            lastActivatedAt: sequence
        )
        if !pendingImportedURLs.isEmpty {
            let queued = pendingImportedURLs
            pendingImportedURLs.removeAll()
            importURLs(queued)
        }
        prune()
    }

    func requestTabSelection(_ tab: ConverterTab) {
        if tab == .studio && !ConverterTab.isStudioSupported {
            return
        }
        prune()
        if let session = activeSession {
            session.entry.selectTab(tab)
            updateSelectedTab(tab, for: session.viewModel)
        } else {
            pendingRequestedTab = tab
        }
    }

    func requestImportURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        prune()
        if let session = activeSession {
            session.entry.importURLs(urls)
        } else {
            pendingImportedURLs.append(contentsOf: urls)
        }
    }

    func updateSelectedTab(_ tab: ConverterTab, for viewModel: ContentViewModel) {
        let key = ObjectIdentifier(viewModel)
        guard var entry = entries[key] else { return }
        sequence &+= 1
        entry.selectedTab = tab
        entry.lastActivatedAt = sequence
        entries[key] = entry
        prune()
    }

    func unregister(viewModel: ContentViewModel) {
        entries.removeValue(forKey: ObjectIdentifier(viewModel))
        prune()
        if entries.isEmpty {
            SiriSpotlightEntityIndexer.clearAllIndexedEntities()
        }
    }

    var activeSession: (viewModel: ContentViewModel, entry: Entry)? {
        prune()
        guard let best = entries.values.max(by: { $0.lastActivatedAt < $1.lastActivatedAt }),
              let viewModel = best.viewModel else {
            return nil
        }
        return (viewModel, best)
    }

    /// Resolves the most relevant `MediaKind` for an in-app Siri command:
    /// prefers the active tab if it has files (or is a media tab), otherwise falls back to any tab that has files queued.
    func resolveTargetKind(
        in viewModel: ContentViewModel,
        activeTab: ConverterTab
    ) -> ContentViewModel.MediaKind {
        if let activeKind = activeTab.mediaKind {
            let count = activeKind.mediaStateSnapshot(in: viewModel).selectedFileCount
            if count > 0 {
                return activeKind
            }
        }
        for kind in ContentViewModel.MediaKind.allCases {
            if kind.mediaStateSnapshot(in: viewModel).selectedFileCount > 0 {
                return kind
            }
        }
        return activeTab.mediaKind ?? .video
    }

    private func prune() {
        entries = entries.filter { $0.value.viewModel != nil }
    }
}
