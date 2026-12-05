import Foundation
import os

struct SourceSettingsStore {
    nonisolated private static let persistenceQueue = DispatchQueue(
        label: "myconverter.settings.persistence",
        qos: .utility
    )

    let maxEntries: Int

    init(maxEntries: Int = 200) {
        self.maxEntries = maxEntries
    }

    func saveAsync<Value: Encodable>(
        _ settings: Value,
        forKey storageKey: String,
        failureContext: String
    ) {
        let data: Data
        do {
            data = try JSONEncoder().encode(settings)
        } catch {
            ContentViewModel.logger.error(
                "\(failureContext, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            return
        }

        Self.persistenceQueue.async {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    func load<Value: Decodable>(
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
            ContentViewModel.logger.error(
                "\(failureContext, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            return nil
        }
    }

    func upsert<Settings: Equatable>(
        _ updatedSettings: Settings,
        forSourceID sourceID: String,
        in settingsBySourceID: inout [String: Settings]
    ) -> Bool {
        guard settingsBySourceID[sourceID] != updatedSettings else { return false }

        settingsBySourceID[sourceID] = updatedSettings
        if settingsBySourceID.count > maxEntries {
            let overflow = settingsBySourceID.count - maxEntries
            let removableKeys = settingsBySourceID.keys
                .filter { $0 != sourceID }
                .sorted()
                .prefix(overflow)
            for key in removableKeys {
                settingsBySourceID.removeValue(forKey: key)
            }
        }
        return true
    }

    static func flushSync<Settings, Persisted: Encodable>(
        settingsBySourceID: [String: Settings],
        mapToPersisted: (Settings) -> Persisted,
        storageKey: String
    ) {
        guard !settingsBySourceID.isEmpty else { return }
        let persisted = settingsBySourceID.mapValues(mapToPersisted)
        if let data = try? JSONEncoder().encode(persisted) {
            persistenceQueue.sync {
                UserDefaults.standard.set(data, forKey: storageKey)
            }
        }
    }
}
