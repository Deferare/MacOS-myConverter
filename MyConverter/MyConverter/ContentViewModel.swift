import Combine
import Foundation

enum ConverterTab: String, CaseIterable, Identifiable, Hashable {
    case video
    case audio
    case image
    case about

    static let mediaTabs: [Self] = [.video, .audio, .image]
    static let appTabs: [Self] = [.about]

    var id: String { rawValue }

    var title: String { mediaKind?.sidebarTitle ?? "About" }

    var systemImage: String { mediaKind?.sidebarSystemImage ?? "info.circle" }

    init(kind: ContentViewModel.MediaKind) {
        self = Self(rawValue: kind.rawValue) ?? .video
    }
}

@MainActor
final class ContentViewModel: ObservableObject {
    enum ConversionStatusLevel {
        case normal
        case warning
        case error
    }

    enum ImportSource: String, CaseIterable, Identifiable {
        case files
        case photoLibrary

        private static let buttonTitles: [Self: String] = [
            .files: "Files",
            .photoLibrary: "Photo Library"
        ]

        var id: String { rawValue }

        var buttonTitle: String { Self.buttonTitles[self] ?? rawValue.capitalized }
    }

    struct ImportRequest: Equatable, Identifiable {
        let id: UUID
        let kind: MediaKind
        let source: ImportSource

        init(id: UUID = UUID(), kind: MediaKind, source: ImportSource) {
            self.id = id
            self.kind = kind
            self.source = source
        }
    }

    @Published var videoRuntimeState = VideoRuntimeState()
    @Published var imageRuntimeState = ImageRuntimeState()
    @Published var audioRuntimeState = AudioRuntimeState()
    @Published var videoOptionsState = VideoOptionsState() {
        didSet {
            handleVideoOptionsDidChange(from: oldValue)
        }
    }
    @Published var imageOptionsState = ImageOptionsState() {
        didSet {
            handleImageOptionsDidChange(from: oldValue)
        }
    }
    @Published var audioOptionsState = AudioOptionsState() {
        didSet {
            handleAudioOptionsDidChange(from: oldValue)
        }
    }

    @Published var isImporting = false
    @Published var activeImportRequest: ImportRequest?

    let services: PlatformServices
    var settingsState = PersistedSettingsState()
    var taskState = TaskState()
    var capabilityWarmState = CapabilityWarmState()
    var selectionPreparationState = SelectionPreparationState()
    var securityScopeState = SecurityScopeState()

    init(services: PlatformServices) {
        self.services = services
        loadPersistedSourceSettingsState()
        MediaKind.allCases.forEach { $0.applyPlaceholderCapabilities(to: self) }
    }

    convenience init() {
        self.init(services: .makeDefault())
    }

    isolated deinit {
        if taskState.pendingVideoSettingsSaveTask != nil {
            Self.flushPersistedSettingsSync(
                settingsBySourceID: settingsState.videoSettingsBySourceID,
                mapToPersisted: PersistedVideoConversionSettings.init(from:),
                storageKey: settingsState.videoStorageKey
            )
        }
        if taskState.pendingImageSettingsSaveTask != nil {
            Self.flushPersistedSettingsSync(
                settingsBySourceID: settingsState.imageSettingsBySourceID,
                mapToPersisted: PersistedImageConversionSettings.init(from:),
                storageKey: settingsState.imageStorageKey
            )
        }
        if taskState.pendingAudioSettingsSaveTask != nil {
            Self.flushPersistedSettingsSync(
                settingsBySourceID: settingsState.audioSettingsBySourceID,
                mapToPersisted: PersistedAudioConversionSettings.init(from:),
                storageKey: settingsState.audioStorageKey
            )
        }
        taskState.cancelAll()
        if let stagedLease = selectionPreparationState.preparedSingleVideoSelection?.preparedSourceContext.stagedInputLease {
            FFmpegStagingSupport.releaseLease(stagedLease)
        }
        let retained = securityScopeState.retainedByPath.values
        for entry in retained {
            if entry.shouldStopAccessing {
                entry.url.stopAccessingSecurityScopedResource()
            }
            Self.cleanupManagedTemporaryImportIfNeeded(for: entry.url)
        }
    }

    private func handleVideoOptionsDidChange(from oldValue: VideoOptionsState) {
        guard !settingsState.isApplyingVideoSettings else { return }
        var oldWithoutDir = oldValue
        oldWithoutDir.selectedOutputDirectoryURL = videoOptionsState.selectedOutputDirectoryURL
        guard oldWithoutDir != videoOptionsState else { return }

        settingsState.pendingStoredSettingsSourceIDByKind[.video] = nil
        withSettingsApplicationFlag(\.settingsState.isApplyingVideoSettings) {
            if oldValue.selectedOutputFormat != videoOptionsState.selectedOutputFormat {
                refreshVideoCodecOptions()
            } else if oldValue.selectedVideoEncoder != videoOptionsState.selectedVideoEncoder ||
                        oldValue.selectedAudioEncoder != videoOptionsState.selectedAudioEncoder {
                normalizeVideoOptionDependencies()
            }
        }
        persistCurrentVideoSourceSettingsIfNeeded()
    }

    private func handleImageOptionsDidChange(from oldValue: ImageOptionsState) {
        guard !settingsState.isApplyingImageSettings else { return }
        var oldWithoutDir = oldValue
        oldWithoutDir.selectedOutputDirectoryURL = imageOptionsState.selectedOutputDirectoryURL
        guard oldWithoutDir != imageOptionsState else { return }

        settingsState.pendingStoredSettingsSourceIDByKind[.image] = nil
        persistCurrentImageSourceSettingsIfNeeded()
    }

    private func handleAudioOptionsDidChange(from oldValue: AudioOptionsState) {
        guard !settingsState.isApplyingAudioSettings else { return }
        var oldWithoutDir = oldValue
        oldWithoutDir.selectedOutputDirectoryURL = audioOptionsState.selectedOutputDirectoryURL
        guard oldWithoutDir != audioOptionsState else { return }

        settingsState.pendingStoredSettingsSourceIDByKind[.audio] = nil
        withSettingsApplicationFlag(\.settingsState.isApplyingAudioSettings) {
            if oldValue.selectedOutputFormat != audioOptionsState.selectedOutputFormat {
                refreshAudioCodecOptions()
            } else if oldValue.selectedOutputEncoder != audioOptionsState.selectedOutputEncoder {
                normalizeAudioOptionDependencies()
            }
        }
        persistCurrentAudioSourceSettingsIfNeeded()
    }
}
