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
    case studio
    case about

    /// Studio tab requires OS 27+ for Apple Intelligence (`FoundationModels` DynamicProfile & Tool-Calling).
    nonisolated static var isStudioSupported: Bool {
        if #available(iOS 27.0, macOS 27.0, *) {
            return true
        }
        return false
    }

    static var mediaTabs: [Self] {
        isStudioSupported ? [.video, .audio, .image, .studio] : [.video, .audio, .image]
    }
    static let appTabs: [Self] = [.about]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .studio:
            return String(localized: "Studio")
        case .about:
            return String(localized: "About")
        default:
            return mediaKind?.sidebarTitle ?? String(localized: "About")
        }
    }

    var systemImage: String {
        switch self {
        case .studio:
            return "sparkles"
        case .about:
            return "info.circle"
        default:
            return mediaKind?.sidebarSystemImage ?? "info.circle"
        }
    }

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
    let studioModel = StudioWorkspaceModel()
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

    enum AppAlert: Equatable, Identifiable {
        case message(id: UUID = UUID(), title: String, message: String)
        #if os(iOS)
        case ios4KDownscalePrompt(id: UUID = UUID())
        case iosBackgroundExpiration(id: UUID = UUID())
        #elseif os(macOS)
        case macH2644KDownscalePrompt(id: UUID = UUID())
        #endif

        var id: UUID {
            switch self {
            case let .message(id, _, _):
                return id
            #if os(iOS)
            case let .ios4KDownscalePrompt(id):
                return id
            case let .iosBackgroundExpiration(id):
                return id
            #elseif os(macOS)
            case let .macH2644KDownscalePrompt(id):
                return id
            #endif
            }
        }

        fileprivate var deduplicationKey: String {
            switch self {
            case let .message(_, title, message):
                return "message:\(title):\(message)"
            #if os(iOS)
            case .ios4KDownscalePrompt:
                return "ios4KDownscalePrompt"
            case .iosBackgroundExpiration:
                return "iosBackgroundExpiration"
            #elseif os(macOS)
            case .macH2644KDownscalePrompt:
                return "macH2644KDownscalePrompt"
            #endif
            }
        }
    }

    var isImporting = false
    var activeImportRequest: ImportRequest?
    var activeAlert: AppAlert?

    @ObservationIgnored private var pendingAlerts: [AppAlert] = []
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

    var isAnyConversionActive: Bool {
        videoRuntimeState.media.isConverting
            || videoRuntimeState.media.isPreparingConversion
            || imageRuntimeState.media.isConverting
            || imageRuntimeState.media.isPreparingConversion
            || audioRuntimeState.media.isConverting
            || audioRuntimeState.media.isPreparingConversion
    }

    func enqueueAlert(_ alert: AppAlert) {
        if activeAlert?.deduplicationKey == alert.deduplicationKey
            || pendingAlerts.contains(where: { $0.deduplicationKey == alert.deduplicationKey }) {
            return
        }
        if activeAlert == nil {
            activeAlert = alert
        } else {
            pendingAlerts.append(alert)
        }
    }

    func enqueueMessageAlert(title: String, message: String) {
        enqueueAlert(.message(title: title, message: message))
    }

    func dismissActiveAlert() {
        activeAlert = nil
        guard !pendingAlerts.isEmpty else { return }
        let next = pendingAlerts.removeFirst()
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            if self.activeAlert == nil {
                self.activeAlert = next
            } else {
                self.pendingAlerts.insert(next, at: 0)
            }
        }
    }

    init(services: PlatformServices) {
        self.services = services
        loadPersistedSourceSettingsState()
        for kind in MediaKind.allCases {
            kind.applyPlaceholderCapabilities(to: self)
        }
    }

    convenience init() {
        self.init(services: .makeDefault())
    }

    func flushPendingSettingsSaves() {
        if taskState.pendingVideoSettingsSaveTask != nil {
            taskState.pendingVideoSettingsSaveTask?.cancel()
            taskState.pendingVideoSettingsSaveTask = nil
            SourceSettingsStore.flushSync(
                settingsBySourceID: settingsState.videoSettingsBySourceID,
                mapToPersisted: PersistedVideoConversionSettings.init(from:),
                storageKey: settingsState.videoStorageKey
            )
        }
        if taskState.pendingImageSettingsSaveTask != nil {
            taskState.pendingImageSettingsSaveTask?.cancel()
            taskState.pendingImageSettingsSaveTask = nil
            SourceSettingsStore.flushSync(
                settingsBySourceID: settingsState.imageSettingsBySourceID,
                mapToPersisted: PersistedImageConversionSettings.init(from:),
                storageKey: settingsState.imageStorageKey
            )
        }
        if taskState.pendingAudioSettingsSaveTask != nil {
            taskState.pendingAudioSettingsSaveTask?.cancel()
            taskState.pendingAudioSettingsSaveTask = nil
            SourceSettingsStore.flushSync(
                settingsBySourceID: settingsState.audioSettingsBySourceID,
                mapToPersisted: PersistedAudioConversionSettings.init(from:),
                storageKey: settingsState.audioStorageKey
            )
        }
    }

    isolated deinit {
        flushPendingSettingsSaves()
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
        if !kind.isConversionBusy(in: self),
           oldValue[keyPath: outputDirectoryKeyPath]?.standardizedFileURL != currentValue[keyPath: outputDirectoryKeyPath]?.standardizedFileURL {
            kind.resetConversionOutputs(in: self)
        }
        var oldWithoutDirectory = oldValue
        oldWithoutDirectory[keyPath: outputDirectoryKeyPath] = currentValue[keyPath: outputDirectoryKeyPath]
        guard oldWithoutDirectory != currentValue else { return }

        kind.cancelPreflightCheck(in: self)
        if !kind.isConversionBusy(in: self) {
            kind.resetConversionOutputs(in: self)
            #if os(iOS)
            if kind == .video {
                videoBatchExceeds4KOnOriginal = false
            }
            #endif
        }
        settingsState.pendingStoredSettingsSourceIDByKind[kind] = nil
        if let updateDependencies {
            withSettingsApplicationFlag(isApplyingKeyPath, operation: updateDependencies)
        }
        persist()
    }
}
