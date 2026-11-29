import Combine
import Foundation
import os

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
    nonisolated static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "MyConverter",
        category: "ContentViewModel"
    )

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
            handleOptionsDidChange(
                kind: .video,
                from: oldValue,
                to: videoOptionsState,
                isApplyingKeyPath: \.settingsState.isApplyingVideoSettings,
                outputDirectoryKeyPath: \.selectedOutputDirectoryURL,
                updateDependencies: {
                    if oldValue.selectedOutputFormat != self.videoOptionsState.selectedOutputFormat {
                        self.refreshVideoCodecOptions()
                    } else if oldValue.selectedVideoEncoder != self.videoOptionsState.selectedVideoEncoder ||
                                oldValue.selectedAudioEncoder != self.videoOptionsState.selectedAudioEncoder {
                        self.normalizeVideoOptionDependencies()
                    }
                },
                persist: persistCurrentVideoSourceSettingsIfNeeded
            )
        }
    }
    @Published var imageOptionsState = ImageOptionsState() {
        didSet {
            handleOptionsDidChange(
                kind: .image,
                from: oldValue,
                to: imageOptionsState,
                isApplyingKeyPath: \.settingsState.isApplyingImageSettings,
                outputDirectoryKeyPath: \.selectedOutputDirectoryURL,
                persist: persistCurrentImageSourceSettingsIfNeeded
            )
        }
    }
    @Published var audioOptionsState = AudioOptionsState() {
        didSet {
            handleOptionsDidChange(
                kind: .audio,
                from: oldValue,
                to: audioOptionsState,
                isApplyingKeyPath: \.settingsState.isApplyingAudioSettings,
                outputDirectoryKeyPath: \.selectedOutputDirectoryURL,
                updateDependencies: {
                    if oldValue.selectedOutputFormat != self.audioOptionsState.selectedOutputFormat {
                        self.refreshAudioCodecOptions()
                    } else if oldValue.selectedOutputEncoder != self.audioOptionsState.selectedOutputEncoder {
                        self.normalizeAudioOptionDependencies()
                    }
                },
                persist: persistCurrentAudioSourceSettingsIfNeeded
            )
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
        for entry in securityScopeState.retainedByPath.values {
            if entry.shouldStopAccessing {
                entry.url.stopAccessingSecurityScopedResource()
            }
            Self.cleanupManagedTemporaryImportIfNeeded(for: entry.url)
        }
    }

    private func handleOptionsDidChange<Options: Equatable>(
        kind: MediaKind,
        from oldValue: Options,
        to currentValue: Options,
        isApplyingKeyPath: ReferenceWritableKeyPath<ContentViewModel, Bool>,
        outputDirectoryKeyPath: WritableKeyPath<Options, URL?>,
        updateDependencies: (() -> Void)? = nil,
        persist: () -> Void
    ) {
        guard !self[keyPath: isApplyingKeyPath] else { return }
        var oldWithoutDirectory = oldValue
        oldWithoutDirectory[keyPath: outputDirectoryKeyPath] = currentValue[keyPath: outputDirectoryKeyPath]
        guard oldWithoutDirectory != currentValue else { return }

        settingsState.pendingStoredSettingsSourceIDByKind[kind] = nil
        if let updateDependencies {
            withSettingsApplicationFlag(isApplyingKeyPath, operation: updateDependencies)
        }
        persist()
    }
}
