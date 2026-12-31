import Combine
import Foundation

/// 城市选择器的本地使用记录：常用城市与最近使用城市。
/// 身份统一使用 `CityIdentity.key`，避免同名城市或不同译名互相污染。
@MainActor
final class CityUsageStore: ObservableObject {
    static let favoriteDefaultsKey = "city.usage.favoriteKeys.v1"
    static let favoriteStateDefaultsKey = "city.usage.favoriteStates.v1"
    static let recentDefaultsKey = "city.usage.recentKeys.v1"
    static let maximumRecentCount = 8

    @Published private(set) var favoriteKeys: [String]
    private(set) var recentKeys: [String]

    private let defaults: UserDefaults
    private let favoriteSync: (any CloudFavoriteCitySyncing)?
    private let notificationCenter: NotificationCenter
    private var favoriteStates: [String: CloudFavoriteCityState]
    private var favoriteObserver: NSObjectProtocol?

    convenience init(
        defaults: UserDefaults = .standard,
        notificationCenter: NotificationCenter = .default
    ) {
        self.init(
            defaults: defaults,
            favoriteSync: CloudSettingsSynchronizer.shared,
            notificationCenter: notificationCenter
        )
    }

    init(
        defaults: UserDefaults,
        favoriteSync: (any CloudFavoriteCitySyncing)?,
        notificationCenter: NotificationCenter = .default
    ) {
        self.defaults = defaults
        self.favoriteSync = favoriteSync
        self.notificationCenter = notificationCenter
        favoriteKeys = Self.unique(
            defaults.stringArray(forKey: Self.favoriteDefaultsKey) ?? []
        )
        recentKeys = Array(
            Self.unique(
                defaults.stringArray(forKey: Self.recentDefaultsKey) ?? []
            ).prefix(Self.maximumRecentCount)
        )
        favoriteStates = Self.loadFavoriteStates(from: defaults)

        reconcileLegacyFavoritesWithStatesIfNeeded()
        mergeWithCloud()

        favoriteObserver = notificationCenter.addObserver(
            forName: .cloudFavoriteStatesDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                self?.handleFavoriteStatesDidChange(notification)
            }
        }
    }

    deinit {
        if let favoriteObserver {
            notificationCenter.removeObserver(favoriteObserver)
        }
    }

    func isFavorite(_ city: CitySuggestion) -> Bool {
        favoriteKeys.contains(key(for: city))
    }

    @discardableResult
    func toggleFavorite(_ city: CitySuggestion) -> Bool {
        let cityKey = key(for: city)
        let isNowFavorite = !favoriteKeys.contains(cityKey)
        let state = CloudFavoriteCityState(
            cityKey: cityKey,
            isFavorite: isNowFavorite
        )

        favoriteStates[cityKey] = state
        favoriteKeys = Self.canonicalFavoriteKeys(from: favoriteStates)
        persistFavorites()
        favoriteSync?.pushFavoriteState(state)
        return isNowFavorite
    }

    func recordUsage(_ city: CitySuggestion) {
        let cityKey = key(for: city)
        recentKeys.removeAll { $0 == cityKey }
        recentKeys.insert(cityKey, at: 0)
        if recentKeys.count > Self.maximumRecentCount {
            recentKeys.removeLast(recentKeys.count - Self.maximumRecentCount)
        }
        defaults.set(recentKeys, forKey: Self.recentDefaultsKey)
    }

    private func key(for city: CitySuggestion) -> String {
        CityIdentity.key(cityEn: city.cityEn, timezoneId: city.timezoneId)
    }

    private func reconcileLegacyFavoritesWithStatesIfNeeded() {
        guard !favoriteStates.isEmpty else { return }

        let favoriteKeySet = Set(favoriteKeys)
        let now = Date()
        for cityKey in favoriteKeys {
            guard favoriteStates[cityKey]?.isFavorite == false else {
                continue
            }
            favoriteStates[cityKey] = CloudFavoriteCityState(
                cityKey: cityKey,
                isFavorite: true,
                updatedAt: now
            )
        }
        let missingFavoriteKeys = favoriteStates.compactMap {
            cityKey, state -> String? in
            guard state.isFavorite,
                  !favoriteKeySet.contains(cityKey) else {
                return nil
            }
            return cityKey
        }
        for cityKey in missingFavoriteKeys {
            favoriteStates[cityKey] = CloudFavoriteCityState(
                cityKey: cityKey,
                isFavorite: false,
                updatedAt: now
            )
        }
    }

    private func mergeWithCloud() {
        let cloudStates = favoriteSync?.favoriteStatesForMerge() ?? [:]
        var mergedStates = favoriteStates
        var statesToPush: [CloudFavoriteCityState] = []
        var didChangeLocalState = false

        let migrationDate = Date()
        for (index, cityKey) in favoriteKeys.enumerated() {
            if mergedStates[cityKey] == nil,
               cloudStates[cityKey] == nil {
                mergedStates[cityKey] = CloudFavoriteCityState(
                    cityKey: cityKey,
                    isFavorite: true,
                    updatedAt: migrationDate.addingTimeInterval(
                        -Double(index) / 1_000
                    )
                )
                didChangeLocalState = true
            }
        }

        var cityKeys = Set(mergedStates.keys)
        cityKeys.formUnion(cloudStates.keys)
        for cityKey in cityKeys {
            let local = mergedStates[cityKey]
            let cloud = cloudStates[cityKey]
            switch (local, cloud) {
            case (nil, let cloud?):
                mergedStates[cityKey] = cloud
                didChangeLocalState = true

            case (let local?, nil):
                statesToPush.append(local)

            case (let local?, let cloud?):
                if cloud.wins(over: local) {
                    mergedStates[cityKey] = cloud
                    didChangeLocalState = true
                } else if local.wins(over: cloud) {
                    statesToPush.append(local)
                } else {
                    mergedStates[cityKey] = cloud
                }

            case (nil, nil):
                break
            }
        }

        favoriteStates = mergedStates
        let mergedFavorites = Self.canonicalFavoriteKeys(
            from: mergedStates
        )
        if didChangeLocalState || mergedFavorites != favoriteKeys {
            favoriteKeys = mergedFavorites
            persistFavorites()
        }
        for state in statesToPush {
            favoriteSync?.pushFavoriteState(state)
        }
    }

    private func handleFavoriteStatesDidChange(
        _ notification: Notification
    ) {
        guard let incomingStates = notification.userInfo?[
            CloudSettingsSynchronizer.favoriteStatesUserInfoKey
        ] as? [String: CloudFavoriteCityState],
        !incomingStates.isEmpty else {
            return
        }

        var didChange = false
        var statesToPush: [CloudFavoriteCityState] = []

        for (cityKey, incoming) in incomingStates {
            if let local = favoriteStates[cityKey] {
                if incoming.wins(over: local) {
                    favoriteStates[cityKey] = incoming
                    didChange = true
                } else if local.wins(over: incoming) {
                    statesToPush.append(local)
                }
            } else {
                favoriteStates[cityKey] = incoming
                didChange = true
            }
        }

        let mergedFavorites = Self.canonicalFavoriteKeys(
            from: favoriteStates
        )
        if didChange || mergedFavorites != favoriteKeys {
            favoriteKeys = mergedFavorites
            persistFavorites()
        }
        for state in statesToPush {
            favoriteSync?.pushFavoriteState(state)
        }
    }

    private func persistFavorites() {
        defaults.set(favoriteKeys, forKey: Self.favoriteDefaultsKey)
        if let data = try? CloudDataSyncCodec.encode(favoriteStates) {
            defaults.set(data, forKey: Self.favoriteStateDefaultsKey)
        }
    }

    private static func loadFavoriteStates(
        from defaults: UserDefaults
    ) -> [String: CloudFavoriteCityState] {
        guard let data = defaults.data(
            forKey: favoriteStateDefaultsKey
        ),
        let states = try? CloudDataSyncCodec.decode(
            [String: CloudFavoriteCityState].self,
            from: data
        ) else {
            return [:]
        }
        return states
    }

    private static func canonicalFavoriteKeys(
        from states: [String: CloudFavoriteCityState]
    ) -> [String] {
        states.values
            .filter(\.isFavorite)
            .sorted {
                if $0.updatedAt != $1.updatedAt {
                    return $0.updatedAt > $1.updatedAt
                }
                return $0.cityKey < $1.cityKey
            }
            .map(\.cityKey)
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
