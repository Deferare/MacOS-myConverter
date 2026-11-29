import Foundation
import os

private let persistedSettingsSaveQueue = DispatchQueue(
    label: "myconverter.settings.persistence",
    qos: .utility
)

extension ContentViewModel {
    struct StoredAudioEncodingSettings {
        let encoder: AudioEncoderOption
        let mode: AudioModeOption
        let sampleRate: SampleRateOption
        let bitRate: AudioBitRateOption
    }

    static let maxPersistedSourceSettingsEntries = 200
    static let videoSourceSettingsStorageKey = PersistedSettingsState().videoStorageKey
    static let imageSourceSettingsStorageKey = PersistedSettingsState().imageStorageKey
    static let audioSourceSettingsStorageKey = PersistedSettingsState().audioStorageKey

    static func storedAudioEncodingSettings(
        from selection: AudioEncodingSelectionState
    ) -> StoredAudioEncodingSettings {
        StoredAudioEncodingSettings(
            encoder: selection.selectedEncoder,
            mode: selection.selectedMode,
            sampleRate: selection.selectedSampleRate,
            bitRate: selection.selectedBitRate
        )
    }

    static func applyStoredAudioEncodingSettings(
        _ settings: StoredAudioEncodingSettings,
        to viewModel: ContentViewModel,
        encoder: ReferenceWritableKeyPath<ContentViewModel, AudioEncoderOption>,
        mode: ReferenceWritableKeyPath<ContentViewModel, AudioModeOption>,
        sampleRate: ReferenceWritableKeyPath<ContentViewModel, SampleRateOption>,
        bitRate: ReferenceWritableKeyPath<ContentViewModel, AudioBitRateOption>
    ) {
        viewModel[keyPath: encoder] = settings.encoder
        viewModel[keyPath: mode] = settings.mode
        viewModel[keyPath: sampleRate] = settings.sampleRate
        viewModel[keyPath: bitRate] = settings.bitRate
    }

    func saveSettings<Value: Encodable>(
        _ settings: Value,
        forKey storageKey: String,
        failureContext: String
    ) {
        persistedSettingsSaveQueue.async {
            do {
                let data = try JSONEncoder().encode(settings)
                UserDefaults.standard.set(data, forKey: storageKey)
            } catch {
                ContentViewModel.logger.error("\(failureContext, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func loadSettings<Value: Decodable>(
        _ type: Value.Type,
        forKey storageKey: String,
        failureContext: String
    ) -> Value? {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else {
            return nil
        }

        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            ContentViewModel.logger.error("\(failureContext, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    func loadPersistedSourceSettingsState() {
        settingsState.videoSettingsBySourceID =
            loadPersistedSourceSettings(
                [String: PersistedVideoConversionSettings].self,
                storageKey: Self.videoSourceSettingsStorageKey,
                failureContext: MediaKind.video.loadSettingsFailureContext,
                restore: { $0.restoredSettings }
            )
        settingsState.imageSettingsBySourceID =
            loadPersistedSourceSettings(
                [String: PersistedImageConversionSettings].self,
                storageKey: Self.imageSourceSettingsStorageKey,
                failureContext: MediaKind.image.loadSettingsFailureContext,
                restore: { $0.restoredSettings }
            )
        settingsState.audioSettingsBySourceID =
            loadPersistedSourceSettings(
                [String: PersistedAudioConversionSettings].self,
                storageKey: Self.audioSourceSettingsStorageKey,
                failureContext: MediaKind.audio.loadSettingsFailureContext,
                restore: { $0.restoredSettings }
            )
    }

    func persistSourceSettingsIfNeeded<Settings: Equatable>(
        isApplyingStoredSettings: Bool,
        sourceURL: URL?,
        settingsKeyPath: ReferenceWritableKeyPath<ContentViewModel, [String: Settings]>,
        buildSettings: () -> Settings,
        savePersistedSettings: () -> Void
    ) {
        guard !isApplyingStoredSettings, let sourceURL else { return }

        let sourceID = sourceIdentifier(for: sourceURL)
        let updatedSettings = buildSettings()
        var settingsBySourceID = self[keyPath: settingsKeyPath]
        guard settingsBySourceID[sourceID] != updatedSettings else { return }

        settingsBySourceID[sourceID] = updatedSettings
        if settingsBySourceID.count > Self.maxPersistedSourceSettingsEntries {
            let overflow = settingsBySourceID.count - Self.maxPersistedSourceSettingsEntries
            let removableKeys = settingsBySourceID.keys
                .filter { $0 != sourceID }
                .sorted()
                .prefix(overflow)
            for key in removableKeys {
                settingsBySourceID.removeValue(forKey: key)
            }
        }
        self[keyPath: settingsKeyPath] = settingsBySourceID
        savePersistedSettings()
    }

    static func flushPersistedSettingsSync<Settings, Persisted: Encodable>(
        settingsBySourceID: [String: Settings],
        mapToPersisted: (Settings) -> Persisted,
        storageKey: String
    ) {
        guard !settingsBySourceID.isEmpty else { return }
        let persisted = settingsBySourceID.mapValues(mapToPersisted)
        if let data = try? JSONEncoder().encode(persisted) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    func savePersistedSourceSettings<Settings: Equatable, Persisted: Encodable>(
        settingsBySourceID: [String: Settings],
        mapToPersisted: (Settings) -> Persisted,
        storageKey: String,
        failureContext: String
    ) {
        let persisted = settingsBySourceID.mapValues(mapToPersisted)
        saveSettings(
            persisted,
            forKey: storageKey,
            failureContext: failureContext
        )
    }

    func schedulePersistedSourceSettingsSave<Settings: Equatable, Persisted: Encodable>(
        _ pendingSaveTask: ReferenceWritableKeyPath<ContentViewModel, Task<Void, Never>?>,
        settingsKeyPath: ReferenceWritableKeyPath<ContentViewModel, [String: Settings]>,
        mapToPersisted: @escaping (Settings) -> Persisted,
        storageKey: String,
        failureContext: String
    ) {
        scheduleDebouncedTask(pendingSaveTask) { viewModel in
            viewModel.savePersistedSourceSettings(
                settingsBySourceID: viewModel[keyPath: settingsKeyPath],
                mapToPersisted: mapToPersisted,
                storageKey: storageKey,
                failureContext: failureContext
            )
        }
    }

    func loadPersistedSourceSettings<Settings, Persisted: Decodable>(
        _ type: [String: Persisted].Type,
        storageKey: String,
        failureContext: String,
        restore: (Persisted) -> Settings
    ) -> [String: Settings] {
        guard let decoded = loadSettings(
            type,
            forKey: storageKey,
            failureContext: failureContext
        ) else {
            return [:]
        }
        return decoded.mapValues(restore)
    }
}

// MARK: - PersistenceSupport

extension ContentViewModel {
    func clampedProgress(_ rawProgress: Double) -> Double {
        ContentViewModelSupport.clampedProgress(rawProgress)
    }

    func sourceIdentifier(for url: URL) -> String {
        ContentViewModelSupport.sourceIdentifier(for: url)
    }
}

// MARK: - ContentViewModelSettingsSupport

enum ContentViewModelSettingsDefaults {
    static var defaultVideoFormatID: String {
        ContentViewModelSupport.defaultVideoFormat().id
    }

    static var defaultAudioFormatID: String {
        ContentViewModelSupport.defaultAudioFormat().id
    }
}

extension KeyedDecodingContainer {
    func decodeRequiredString(forKey key: Key) throws -> String {
        try decode(String.self, forKey: key)
    }

    func decodeString(forKey key: Key, default defaultValue: String) throws -> String {
        try decodeIfPresent(String.self, forKey: key) ?? defaultValue
    }

    func decodeBool(forKey key: Key, default defaultValue: Bool) throws -> Bool {
        try decodeIfPresent(Bool.self, forKey: key) ?? defaultValue
    }
}

func restoredOption<Option: RawRepresentable>(
    _ rawValue: String,
    default defaultValue: Option
) -> Option where Option.RawValue == String {
    Option(rawValue: rawValue) ?? defaultValue
}
