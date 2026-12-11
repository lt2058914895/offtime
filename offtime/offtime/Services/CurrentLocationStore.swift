import Foundation

/// 当前城市以单一 Codable 值保存，避免名称、英文名和时区出现半写入状态。
struct CurrentLocationStore {
    static let storageKey = "settings_currentLocationV2"
    static let legacyTimezoneKey = "settings_currentCityTimezoneId"
    static let legacyNameKey = "settings_currentCityName"
    static let legacyEnglishNameKey = "settings_currentCityEn"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> StoredCurrentLocation {
        if let data = defaults.data(forKey: Self.storageKey),
           let value = try? JSONDecoder().decode(StoredCurrentLocation.self, from: data),
           let validated = validate(value) {
            removeLegacyKeys()
            return validated
        }

        let migrated = migrateLegacyValue()
        save(migrated)
        return migrated
    }

    @discardableResult
    func save(_ value: StoredCurrentLocation) -> StoredCurrentLocation? {
        guard let validated = validate(value),
              let data = try? JSONEncoder().encode(validated) else {
            return nil
        }
        defaults.set(data, forKey: Self.storageKey)
        removeLegacyKeys()
        return validated
    }

    private func migrateLegacyValue() -> StoredCurrentLocation {
        let timezoneId = defaults.string(forKey: Self.legacyTimezoneKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = defaults.string(forKey: Self.legacyNameKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let storedEnglishName = defaults.string(forKey: Self.legacyEnglishNameKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let timezoneId, !timezoneId.isEmpty,
              TimeZone(identifier: timezoneId) != nil,
              let name, !name.isEmpty else {
            return .systemTimezone
        }

        let englishName: String
        if let storedEnglishName, !storedEnglishName.isEmpty {
            englishName = storedEnglishName
        } else {
            englishName = CityService.matchCity(
                cityName: name,
                timezoneId: timezoneId
            ).en
        }
        return .city(name: name, en: englishName, timezoneId: timezoneId)
    }

    private func validate(_ value: StoredCurrentLocation) -> StoredCurrentLocation? {
        switch value {
        case .systemTimezone:
            return .systemTimezone
        case .city(let name, let en, let timezoneId):
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedEnglishName = en.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedTimezoneId = timezoneId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty,
                  !trimmedTimezoneId.isEmpty,
                  TimeZone(identifier: trimmedTimezoneId) != nil else {
                return nil
            }
            return .city(
                name: trimmedName,
                en: trimmedEnglishName.isEmpty ? trimmedName : trimmedEnglishName,
                timezoneId: trimmedTimezoneId
            )
        }
    }

    private func removeLegacyKeys() {
        defaults.removeObject(forKey: Self.legacyTimezoneKey)
        defaults.removeObject(forKey: Self.legacyNameKey)
        defaults.removeObject(forKey: Self.legacyEnglishNameKey)
    }
}
