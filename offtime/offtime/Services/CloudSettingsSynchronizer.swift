import CryptoKit
import Foundation

nonisolated struct CloudFavoriteCityState:
    Codable,
    Equatable,
    Sendable {
    let cityKey: String
    let isFavorite: Bool
    let updatedAt: Date

    init(
        cityKey: String,
        isFavorite: Bool,
        updatedAt: Date = Date()
    ) {
        self.cityKey = cityKey
        self.isFavorite = isFavorite
        self.updatedAt = Date(
            timeIntervalSince1970:
                floor(updatedAt.timeIntervalSince1970 * 1_000) / 1_000
        )
    }

    func wins(over other: CloudFavoriteCityState) -> Bool {
        if updatedAt != other.updatedAt {
            return updatedAt > other.updatedAt
        }
        // 时间戳相同时优先取消收藏，避免并行操作后旧收藏被恢复。
        return !isFavorite && other.isFavorite
    }
}

extension Notification.Name {
    static let cloudFavoriteStatesDidChange = Notification.Name(
        "lt.offtime.cloudFavoriteStatesDidChange"
    )
}

@MainActor
protocol CloudKeyValueStore: AnyObject {
    var dictionaryRepresentation: [String: Any] { get }
    func object(forKey aKey: String) -> Any?
    func set(_ anObject: Any?, forKey aKey: String)
    func removeObject(forKey aKey: String)
    @discardableResult
    func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: CloudKeyValueStore {}

@MainActor
protocol CloudFavoriteCitySyncing: AnyObject {
    func favoriteStatesForMerge() -> [String: CloudFavoriteCityState]
    func pushFavoriteState(_ state: CloudFavoriteCityState)
}

@MainActor
final class CloudSettingsSynchronizer {
    static let shared = CloudSettingsSynchronizer()
    static let changedLocalKeysUserInfoKey = "changedLocalKeys"
    static let favoriteStatesUserInfoKey = "favoriteStates"
    static let favoriteCloudKeyPrefix = "sync.favorites.v1."
    static let legacyFavoriteCloudKey = "sync.settings.favoriteCityKeys"

    private struct KeyMapping {
        let localKey: String
        let cloudKey: String
    }

    private let defaults: UserDefaults
    private let cloudStore: CloudKeyValueStore
    private let notificationCenter: NotificationCenter
    private let initializedKey = "cloud_settings_sync_initialized_v1"
    private var externalChangeObserver: NSObjectProtocol?

    private let mappings: [KeyMapping] = [
        KeyMapping(
            localKey: "settings_use24Hour",
            cloudKey: "sync.settings.use24Hour"
        ),
        KeyMapping(
            localKey: "settings_themeMode",
            cloudKey: "sync.settings.themeMode"
        ),
        KeyMapping(
            localKey: AppSettings.localWorkdayDefaultsKey,
            cloudKey: "sync.settings.localWorkdayMask"
        ),
        KeyMapping(
            localKey: AppSettings.localWorkStartDefaultsKey,
            cloudKey: "sync.settings.localWorkStartMinutes"
        ),
        KeyMapping(
            localKey: AppSettings.localWorkEndDefaultsKey,
            cloudKey: "sync.settings.localWorkEndMinutes"
        ),
        KeyMapping(
            localKey: "settings_custom_widget_accent",
            cloudKey: "sync.settings.widgetAccent"
        ),
        KeyMapping(
            localKey: "settings_custom_widget_custom_accent",
            cloudKey: "sync.settings.widgetCustomAccent"
        ),
        KeyMapping(
            localKey: "settings_custom_widget_background",
            cloudKey: "sync.settings.widgetBackground"
        ),
        KeyMapping(
            localKey: "settings_custom_widget_background_photo",
            cloudKey: "sync.settings.widgetBackgroundPhoto"
        ),
        KeyMapping(
            localKey: ReminderSoundPreferences.defaultSoundKey,
            cloudKey: "sync.settings.defaultReminderSound"
        ),
    ]

    init(
        defaults: UserDefaults = .standard,
        cloudStore: CloudKeyValueStore = NSUbiquitousKeyValueStore.default,
        notificationCenter: NotificationCenter = .default
    ) {
        self.defaults = defaults
        self.cloudStore = cloudStore
        self.notificationCenter = notificationCenter

        externalChangeObserver = notificationCenter.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: cloudStore,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                self?.handleExternalChange(notification)
            }
        }
    }

    deinit {
        if let externalChangeObserver {
            notificationCenter.removeObserver(externalChangeObserver)
        }
    }

    /// 首次启用时服从已有 iCloud 数据；iCloud 为空时上传本机现值。
    func prepareAtLaunch() {
        migrateLegacyFavoritesIfNeeded()
        let cloudValues = cloudStore.dictionaryRepresentation
        let hasCloudValues = mappings.contains {
            cloudValues[$0.cloudKey] != nil
        }

        if defaults.bool(forKey: initializedKey) {
            copyCloudToDefaults(keys: mappings.map(\.cloudKey))
        } else {
            if hasCloudValues {
                copyCloudToDefaults(keys: mappings.map(\.cloudKey))
            } else {
                pushCurrentValues()
            }
            defaults.set(true, forKey: initializedKey)
        }
        cloudStore.synchronize()
    }

    func favoriteStatesForMerge() -> [String: CloudFavoriteCityState] {
        var result: [String: CloudFavoriteCityState] = [:]
        for (cloudKey, rawValue) in cloudStore.dictionaryRepresentation
        where cloudKey.hasPrefix(Self.favoriteCloudKeyPrefix) {
            guard let data = rawValue as? Data,
                  let state = try? CloudDataSyncCodec.decode(
                      CloudFavoriteCityState.self,
                      from: data
                  ) else {
                continue
            }
            if let existing = result[state.cityKey],
               !state.wins(over: existing) {
                continue
            }
            result[state.cityKey] = state
        }
        return result
    }

    func pushFavoriteState(_ state: CloudFavoriteCityState) {
        guard let data = try? CloudDataSyncCodec.encode(state) else {
            return
        }
        cloudStore.set(
            data,
            forKey: Self.favoriteCloudKey(for: state.cityKey)
        )
        cloudStore.synchronize()
    }

    func pushCurrentValues() {
        var didChange = false
        for mapping in mappings {
            let localValue = defaults.object(forKey: mapping.localKey)
            let cloudValue = cloudStore.object(forKey: mapping.cloudKey)
            if let localValue {
                guard !valuesAreEqual(localValue, cloudValue) else {
                    continue
                }
                cloudStore.set(localValue, forKey: mapping.cloudKey)
                didChange = true
            } else {
                guard cloudValue != nil else { continue }
                cloudStore.removeObject(forKey: mapping.cloudKey)
                didChange = true
            }
        }
        if didChange {
            cloudStore.synchronize()
        }
    }

    private func handleExternalChange(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let reason = userInfo[
                  NSUbiquitousKeyValueStoreChangeReasonKey
              ] as? Int,
              reason != NSUbiquitousKeyValueStoreQuotaViolationChange else {
            return
        }

        let explicitChangedKeys = userInfo[
            NSUbiquitousKeyValueStoreChangedKeysKey
        ] as? [String]
        let changedKeys = explicitChangedKeys
            ?? mappings.map(\.cloudKey)
        let changedKeySet = Set(changedKeys)
        let changedLocalKeys = Set(
            mappings
                .filter { changedKeySet.contains($0.cloudKey) }
                .map(\.localKey)
        )
        copyCloudToDefaults(keys: changedKeys)
        if !changedLocalKeys.isEmpty {
            notificationCenter.post(
                name: .cloudSettingsDidChangeExternally,
                object: nil,
                userInfo: [
                    Self.changedLocalKeysUserInfoKey: changedLocalKeys
                ]
            )
        }

        let favoriteCloudKeys: [String]
        if let explicitChangedKeys {
            favoriteCloudKeys = explicitChangedKeys.filter {
                $0.hasPrefix(Self.favoriteCloudKeyPrefix)
            }
        } else {
            favoriteCloudKeys = cloudStore.dictionaryRepresentation.keys
                .filter {
                    $0.hasPrefix(Self.favoriteCloudKeyPrefix)
                }
        }
        var favoriteStates: [String: CloudFavoriteCityState] = [:]
        for cloudKey in favoriteCloudKeys {
            if let state = cloudFavoriteState(for: cloudKey) {
                favoriteStates[state.cityKey] = state
            }
        }
        if !favoriteStates.isEmpty {
            notificationCenter.post(
                name: .cloudFavoriteStatesDidChange,
                object: nil,
                userInfo: [
                    Self.favoriteStatesUserInfoKey: favoriteStates
                ]
            )
        }
    }

    private func migrateLegacyFavoritesIfNeeded() {
        guard let legacyKeys = cloudStore.object(
            forKey: Self.legacyFavoriteCloudKey
        ) as? [String] else {
            return
        }
        let existingStates = favoriteStatesForMerge()
        for (index, cityKey) in legacyKeys.enumerated()
        where existingStates[cityKey] == nil {
            let state = CloudFavoriteCityState(
                cityKey: cityKey,
                isFavorite: true,
                updatedAt: Date(
                    timeIntervalSince1970:
                        Double(legacyKeys.count - index)
                )
            )
            if let data = try? CloudDataSyncCodec.encode(state) {
                cloudStore.set(
                    data,
                    forKey: Self.favoriteCloudKey(for: cityKey)
                )
            }
        }
        cloudStore.removeObject(
            forKey: Self.legacyFavoriteCloudKey
        )
        cloudStore.synchronize()
    }

    private func cloudFavoriteState(
        for cloudKey: String
    ) -> CloudFavoriteCityState? {
        guard let data = cloudStore.object(
            forKey: cloudKey
        ) as? Data else {
            return nil
        }
        return try? CloudDataSyncCodec.decode(
            CloudFavoriteCityState.self,
            from: data
        )
    }

    private static func favoriteCloudKey(
        for cityKey: String
    ) -> String {
        let digest = SHA256.hash(
            data: Data(cityKey.utf8)
        )
        let hash = digest.map {
            String(format: "%02x", $0)
        }.joined()
        return "\(favoriteCloudKeyPrefix)\(hash)"
    }

    private func copyCloudToDefaults(keys: [String]) {
        let keySet = Set(keys)
        for mapping in mappings where keySet.contains(mapping.cloudKey) {
            if let value = cloudStore.object(forKey: mapping.cloudKey) {
                guard !valuesAreEqual(
                    value,
                    defaults.object(forKey: mapping.localKey)
                ) else {
                    continue
                }
                defaults.set(value, forKey: mapping.localKey)
            } else if defaults.bool(forKey: initializedKey) {
                defaults.removeObject(forKey: mapping.localKey)
            }
        }
    }

    private func valuesAreEqual(_ lhs: Any?, _ rhs: Any?) -> Bool {
        if lhs == nil || rhs == nil {
            return lhs == nil && rhs == nil
        }
        guard let lhs, let rhs else { return false }
        guard let leftObject = lhs as? NSObject,
              let rightObject = rhs as? NSObject else {
            return false
        }
        return leftObject.isEqual(rightObject)
    }
}

extension CloudSettingsSynchronizer: CloudFavoriteCitySyncing {}
