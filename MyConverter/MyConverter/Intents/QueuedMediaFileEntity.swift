import AppIntents
import CoreSpotlight
import CoreTransferable
import Foundation
import UniformTypeIdentifiers

// MARK: - Media Kind AppEnum

nonisolated enum MediaKindChoice: String, AppEnum, Sendable {
    case video
    case image
    case audio

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Media Type"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .video: DisplayRepresentation(title: "Video", image: .init(systemName: "film")),
        .image: DisplayRepresentation(title: "Image", image: .init(systemName: "photo")),
        .audio: DisplayRepresentation(title: "Audio", image: .init(systemName: "waveform"))
    ]

    var mediaKind: ContentViewModel.MediaKind {
        switch self {
        case .video: .video
        case .image: .image
        case .audio: .audio
        }
    }

    init(kind: ContentViewModel.MediaKind) {
        switch kind {
        case .video: self = .video
        case .image: self = .image
        case .audio: self = .audio
        }
    }
}

// MARK: - Queued Media File AppEntity, IndexedEntity & Transferable

struct QueuedMediaFileEntity: IndexedEntity, Transferable, Sendable, Hashable {
    nonisolated static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Queued Media File",
        numericFormat: "\(placeholder: .int) queued media files"
    )

    nonisolated static let defaultQuery = QueuedMediaFileQuery()

    let id: String
    let displayFileName: String
    let displayMediaKind: MediaKindChoice
    let displayTargetFormat: String
    let displayIsConverted: Bool
    let sourceURL: URL
    let convertedURL: URL?

    @Property(title: "File Name")
    var fileName: String

    @Property(title: "Media Type")
    var mediaKind: MediaKindChoice

    @Property(title: "Target Format")
    var targetFormat: String

    @Property(title: "Is Converted")
    var isConverted: Bool

    @DeferredProperty(title: "Resolution")
    var resolution: String? {
        get async {
            let metadata = await FileRowMetadataLoader.loadSourceMetadata(for: sourceURL)
            return metadata.dimensionsText
        }
    }

    @DeferredProperty(title: "Codec")
    var codec: String? {
        get async {
            let metadata = await FileRowMetadataLoader.loadSourceMetadata(for: sourceURL)
            if let videoCodec = metadata.videoCodec {
                return videoCodec.uppercased()
            }
            if let audioCodec = metadata.audioCodec {
                return audioCodec.uppercased()
            }
            return nil
        }
    }

    @DeferredProperty(title: "Duration")
    var duration: String? {
        get async {
            let metadata = await FileRowMetadataLoader.loadSourceMetadata(for: sourceURL)
            return metadata.durationText
        }
    }

    @DeferredProperty(title: "File Size")
    var fileSize: String? {
        get async {
            let metadata = await FileRowMetadataLoader.loadSourceMetadata(for: sourceURL)
            guard let sizeBytes = metadata.sizeBytes, sizeBytes > 0 else { return nil }
            return ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        }
    }

    @DeferredProperty(title: "HDR")
    var isHDR: Bool? {
        get async {
            let metadata = await FileRowMetadataLoader.loadSourceMetadata(for: sourceURL)
            return metadata.videoIsHDR
        }
    }

    @DeferredProperty(title: "Has Alpha")
    var hasAlpha: Bool? {
        get async {
            let metadata = await FileRowMetadataLoader.loadSourceMetadata(for: sourceURL)
            if let videoAlpha = metadata.videoHasAlpha { return videoAlpha }
            return metadata.imageHasAlpha
        }
    }

    init(
        id: String,
        fileName: String,
        mediaKind: MediaKindChoice,
        targetFormat: String,
        isConverted: Bool,
        sourceURL: URL,
        convertedURL: URL?
    ) {
        self.id = id
        self.displayFileName = fileName
        self.displayMediaKind = mediaKind
        self.displayTargetFormat = targetFormat
        self.displayIsConverted = isConverted
        self.sourceURL = sourceURL
        self.convertedURL = convertedURL
        self.fileName = fileName
        self.mediaKind = mediaKind
        self.targetFormat = targetFormat
        self.isConverted = isConverted
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
            && lhs.displayFileName == rhs.displayFileName
            && lhs.displayMediaKind == rhs.displayMediaKind
            && lhs.displayTargetFormat == rhs.displayTargetFormat
            && lhs.displayIsConverted == rhs.displayIsConverted
            && lhs.sourceURL == rhs.sourceURL
            && lhs.convertedURL == rhs.convertedURL
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(displayFileName)
        hasher.combine(displayMediaKind)
        hasher.combine(displayTargetFormat)
        hasher.combine(displayIsConverted)
        hasher.combine(sourceURL)
        hasher.combine(convertedURL)
    }

    nonisolated var displayRepresentation: DisplayRepresentation {
        let subtitle: LocalizedStringResource = displayIsConverted
            ? "\(displayTargetFormat) · Converted"
            : "\(displayTargetFormat) · Queued"
        let symbolName: String = switch displayMediaKind {
        case .video: "film"
        case .image: "photo"
        case .audio: "waveform"
        }
        return DisplayRepresentation(
            title: "\(displayFileName)",
            subtitle: subtitle,
            image: .init(systemName: symbolName)
        )
    }

    nonisolated var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.title = displayFileName
        attributes.contentDescription = displayIsConverted
            ? "Converted to \(displayTargetFormat) in MyConverter"
            : "Queued for \(displayTargetFormat) conversion in MyConverter"
        let ext = sourceURL.pathExtension.lowercased()
        attributes.keywords = [
            displayFileName,
            ext,
            displayTargetFormat,
            displayMediaKind.rawValue,
            "MyConverter"
        ].filter { !$0.isEmpty }
        return attributes
    }

    nonisolated static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .item) { entity in
            SentTransferredFile(entity.convertedURL ?? entity.sourceURL)
        }
        ProxyRepresentation(exporting: \.displayFileName)
    }
}

// MARK: - Enumerable & String-Searchable Entity Query

nonisolated struct QueuedMediaFileQuery: EnumerableEntityQuery, EntityStringQuery, Sendable {
    static let findIntentDescription = IntentDescription(
        "Finds media files currently loaded in the open MyConverter window by name, format, or media type.",
        categoryName: "In-App Control",
        searchKeywords: ["queue", "files", "loaded", "video", "image", "audio", "myconverter"]
    )

    func entities(for identifiers: [String]) async throws -> [QueuedMediaFileEntity] {
        let idSet = Set(identifiers)
        return try await allEntities().filter { idSet.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [QueuedMediaFileEntity] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = try await allEntities()
        guard !query.isEmpty else { return all }

        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return all.filter { entity in
            let searchable = Self.searchableText(for: entity)
            return tokens.allSatisfy { token in
                searchable.contains(token)
            }
        }
    }

    func allEntities() async throws -> [QueuedMediaFileEntity] {
        await MainActor.run {
            Self.collectQueuedEntitiesOnMainActor(filterKind: nil)
        }
    }

    func suggestedEntities() async throws -> [QueuedMediaFileEntity] {
        try await allEntities()
    }

    private nonisolated static func searchableText(for entity: QueuedMediaFileEntity) -> String {
        let kindAliases: String = switch entity.displayMediaKind {
        case .video: "video movie clip 동영상 비디오 영상"
        case .image: "image photo picture 이미지 사진 그림"
        case .audio: "audio sound music voice 오디오 음성 소리 음악"
        }
        let statusToken = entity.displayIsConverted ? "converted done 완료 변환됨" : "queued pending 대기"
        return [
            entity.displayFileName.lowercased(),
            entity.sourceURL.pathExtension.lowercased(),
            entity.displayTargetFormat.lowercased(),
            kindAliases,
            statusToken
        ].joined(separator: " ")
    }

    @MainActor
    static func collectQueuedEntitiesOnMainActor(
        filterKind: ContentViewModel.MediaKind?
    ) -> [QueuedMediaFileEntity] {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            return []
        }
        return collectQueuedEntities(in: session.viewModel, filterKind: filterKind)
    }

    @MainActor
    static func collectQueuedEntities(
        in viewModel: ContentViewModel,
        filterKind: ContentViewModel.MediaKind?
    ) -> [QueuedMediaFileEntity] {
        let kinds = filterKind.map { [$0] } ?? ContentViewModel.MediaKind.allCases
        var entities: [QueuedMediaFileEntity] = []

        for kind in kinds {
            let snapshot = kind.mediaStateSnapshot(in: viewModel)
            let targetFormat: String
            switch kind {
            case .video:
                targetFormat = viewModel.videoOptionsState.selectedOutputFormat.displayName
            case .image:
                targetFormat = viewModel.imageOptionsState.selectedOutputFormat.displayName
            case .audio:
                targetFormat = viewModel.audioOptionsState.selectedOutputFormat.displayName
            }

            for url in snapshot.selectedSourceURLs {
                let sourceID = viewModel.sourceIdentifier(for: url)
                let convertedURL = snapshot.convertedOutputURLsBySourceID[sourceID]
                entities.append(
                    QueuedMediaFileEntity(
                        id: "\(kind.rawValue)::\(sourceID)",
                        fileName: url.lastPathComponent,
                        mediaKind: MediaKindChoice(kind: kind),
                        targetFormat: targetFormat,
                        isConverted: convertedURL != nil,
                        sourceURL: url,
                        convertedURL: convertedURL
                    )
                )
            }
        }
        return entities
    }

    @MainActor
    static func primaryVisibleEntity(
        in viewModel: ContentViewModel,
        selectedTab: ConverterTab
    ) -> QueuedMediaFileEntity? {
        if let activeKind = selectedTab.mediaKind,
           let first = collectQueuedEntities(in: viewModel, filterKind: activeKind).first {
            return first
        }
        return collectQueuedEntities(in: viewModel, filterKind: nil).first
    }
}

// MARK: - Spotlight Entity Indexer (Siri AI & Spotlight Content Discovery)

@MainActor
enum SiriSpotlightEntityIndexer {
    static let onscreenActivityType = "com.deferare.MyConverter.ViewingQueuedMedia"

    private static var lastIndexedIDs: Set<String> = []

    static func syncActiveQueue(in viewModel: ContentViewModel) {
        let entities = QueuedMediaFileQuery.collectQueuedEntities(in: viewModel, filterKind: nil)
        let currentIDs = Set(entities.map(\.id))
        let removedIDs = Array(lastIndexedIDs.subtracting(currentIDs))
        lastIndexedIDs = currentIDs

        Task.detached(priority: .utility) {
            let index = CSSearchableIndex.default()
            if !removedIDs.isEmpty {
                try? await index.deleteAppEntities(
                    identifiedBy: removedIDs,
                    ofType: QueuedMediaFileEntity.self
                )
            }
            if !entities.isEmpty {
                try? await index.indexAppEntities(entities)
            }
        }
    }

    static func clearAllIndexedEntities() {
        let staleIDs = Array(lastIndexedIDs)
        lastIndexedIDs.removeAll()
        guard !staleIDs.isEmpty else { return }
        Task.detached(priority: .utility) {
            try? await CSSearchableIndex.default().deleteAppEntities(
                identifiedBy: staleIDs,
                ofType: QueuedMediaFileEntity.self
            )
        }
    }
}
