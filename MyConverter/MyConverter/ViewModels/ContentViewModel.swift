import Foundation
import Observation
import os
#if os(iOS)
import UIKit
#endif

enum ConverterTab: String, CaseIterable, Identifiable, Hashable {
    case video
    case audio
    case image
    case about

    static let mediaTabs: [Self] = [.video, .audio, .image]
    static let appTabs: [Self] = [.about]

    var id: String { rawValue }

    var title: String { mediaKind?.sidebarTitle ?? String(localized: "About") }

    var systemImage: String { mediaKind?.sidebarSystemImage ?? "info.circle" }

    init(kind: ContentViewModel.MediaKind) {
        self = Self(rawValue: kind.rawValue) ?? .video
    }
}

@MainActor
@Observable
final class ContentViewModel {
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

        var id: String { rawValue }

        var buttonTitle: String {
            switch self {
            case .files:
                return String(localized: "Files")
            case .photoLibrary:
                return String(localized: "Photo Library")
            }
        }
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

    var videoRuntimeState = VideoRuntimeState()
    var imageRuntimeState = ImageRuntimeState()
    var audioRuntimeState = AudioRuntimeState()
    var videoOptionsState = VideoOptionsState() {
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
    var imageOptionsState = ImageOptionsState() {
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
    var audioOptionsState = AudioOptionsState() {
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

    struct ConversionResultAlert: Equatable {
        let title: String
        let message: String
    }

    var isImporting = false
    var activeImportRequest: ImportRequest?
    var lowDiskSpaceAlertMessage: String?
    var conversionResultAlert: ConversionResultAlert?
    #if os(iOS)
    var shouldPrompt4KDownscale = false
    var shouldShowBackgroundExpirationAlert = false
    #elseif os(macOS)
    var shouldPromptMacH2644KDownscale = false
    #endif

    @ObservationIgnored let services: PlatformServices
    @ObservationIgnored let sourceSettingsStore = SourceSettingsStore()
    @ObservationIgnored let securityScopeManager = SecurityScopeManager()
    @ObservationIgnored var settingsState = PersistedSettingsState()
    @ObservationIgnored var taskState = TaskState()
    @ObservationIgnored var capabilityWarmState = CapabilityWarmState()
    @ObservationIgnored var selectionPreparationState = SelectionPreparationState()
    #if os(iOS)
    @ObservationIgnored private var activeIdleTimerDisableCount = 0
    @ObservationIgnored var videoBatchExceeds4KOnOriginal = false
    #endif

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
            SourceSettingsStore.flushSync(
                settingsBySourceID: settingsState.videoSettingsBySourceID,
                mapToPersisted: PersistedVideoConversionSettings.init(from:),
                storageKey: settingsState.videoStorageKey
            )
        }
        if taskState.pendingImageSettingsSaveTask != nil {
            SourceSettingsStore.flushSync(
                settingsBySourceID: settingsState.imageSettingsBySourceID,
                mapToPersisted: PersistedImageConversionSettings.init(from:),
                storageKey: settingsState.imageStorageKey
            )
        }
        if taskState.pendingAudioSettingsSaveTask != nil {
            SourceSettingsStore.flushSync(
                settingsBySourceID: settingsState.audioSettingsBySourceID,
                mapToPersisted: PersistedAudioConversionSettings.init(from:),
                storageKey: settingsState.audioStorageKey
            )
        }
        taskState.cancelAll()
        if let stagedLease = selectionPreparationState.preparedSingleVideoSelection?.preparedSourceContext.stagedInputLease {
            FFmpegStagingSupport.releaseLease(stagedLease)
        }
        #if os(iOS)
        if activeIdleTimerDisableCount > 0 {
            activeIdleTimerDisableCount = 0
            UIApplication.shared.isIdleTimerDisabled = false
        }
        #endif
        securityScopeManager.releaseAll()
    }

    #if os(iOS)
    func acquireIdleTimerDisable() {
        activeIdleTimerDisableCount += 1
        if activeIdleTimerDisableCount == 1 {
            UIApplication.shared.isIdleTimerDisabled = true
        }
    }

    func releaseIdleTimerDisable() {
        guard activeIdleTimerDisableCount > 0 else { return }
        activeIdleTimerDisableCount -= 1
        if activeIdleTimerDisableCount == 0 {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
    #endif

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
