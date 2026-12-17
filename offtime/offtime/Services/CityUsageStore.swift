import Foundation

/// 城市选择器的本地使用记录：常用城市与最近使用城市。
/// 身份统一使用 `CityIdentity.key`，避免同名城市或不同译名互相污染。
@MainActor
final class CityUsageStore {
    static let favoriteDefaultsKey = "city.usage.favoriteKeys.v1"
    static let recentDefaultsKey = "city.usage.recentKeys.v1"
    static let maximumRecentCount = 8

    private let defaults: UserDefaults
    private(set) var favoriteKeys: [String]
    private(set) var recentKeys: [String]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favoriteKeys = Self.unique(
            defaults.stringArray(forKey: Self.favoriteDefaultsKey) ?? []
        )
        recentKeys = Array(
            Self.unique(
                defaults.stringArray(forKey: Self.recentDefaultsKey) ?? []
            ).prefix(Self.maximumRecentCount)
        )
    }

    func isFavorite(_ city: CitySuggestion) -> Bool {
        favoriteKeys.contains(key(for: city))
    }

    @discardableResult
    func toggleFavorite(_ city: CitySuggestion) -> Bool {
        let cityKey = key(for: city)
        if let index = favoriteKeys.firstIndex(of: cityKey) {
            favoriteKeys.remove(at: index)
            persistFavorites()
            return false
        }
        favoriteKeys.insert(cityKey, at: 0)
        persistFavorites()
        return true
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

    private func persistFavorites() {
        defaults.set(favoriteKeys, forKey: Self.favoriteDefaultsKey)
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
