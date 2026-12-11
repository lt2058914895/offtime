import Foundation
import SwiftData

@MainActor
final class CityService {
    static let shared = CityService()
    
    private init() {}

    // MARK: - ModelContext 获取
    
    /// 由 AppEnvironment 在启动时注入；容器创建失败时保持 nil。
    private(set) var modelContainer: ModelContainer?

    func configure(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
    }

    // MARK: - City Name Matching（静态方法，供 AppEnvironment 等外部调用）
    
    /// 内置城市目录在进程内只读取、解码一次。
    nonisolated private static let catalog: [CitySuggestion] = {
        guard let url = Bundle.main.url(forResource: "cities", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let cities = try? JSONDecoder().decode([CitySuggestion].self, from: data) else {
            return []
        }
        return cities
    }()

    nonisolated private static let countryCodesByIdentity: [String: String] = {
        var result: [String: String] = [:]
        for city in catalog where !city.country.isEmpty {
            result[CityIdentity.key(cityEn: city.cityEn, timezoneId: city.timezoneId)] = city.country
        }
        return result
    }()

    nonisolated private static let cityByTimezone: [String: CitySuggestion] = {
        var result: [String: CitySuggestion] = [:]
        for city in catalog where result[city.timezoneId] == nil {
            result[city.timezoneId] = city
        }
        return result
    }()

    nonisolated private static let workdaysByIdentity: [String: Workweek] = {
        var result: [String: Workweek] = [:]
        for city in catalog {
            guard let workdays = city.workdays.flatMap(Workweek.init(isoDays:)) else { continue }
            result[CityIdentity.key(cityEn: city.cityEn, timezoneId: city.timezoneId)] = workdays
        }
        return result
    }()

    /// 全量城市目录（已做进程级缓存），供城市选择页等需要完整列表的场景复用。
    nonisolated static func allCities() -> [CitySuggestion]? {
        catalog.isEmpty ? nil : catalog
    }

    /// 在内置城市列表中查找与指定时区匹配的城市；找不到则用时区标识符派生名称。
    nonisolated static func matchCity(for timezoneId: String) -> (name: String, en: String) {
        if let match = cityByTimezone[timezoneId] {
            return (match.cityName, match.cityEn)
        }
        let raw = timezoneId.split(separator: "/").last.map(String.init) ?? timezoneId
        let derived = raw.replacingOccurrences(of: "_", with: " ")
        return (derived, derived)
    }

    /// 按中文名 + 时区匹配城市。用于旧数据缺少英文名时回填，避免同一时区下误取目录中的首个城市。
    nonisolated static func matchCity(cityName: String, timezoneId: String) -> (name: String, en: String) {
        if let match = catalog.first(where: {
            $0.cityName == cityName && $0.timezoneId == timezoneId
        }) {
            return (match.cityName, match.cityEn)
        }
        return matchCity(for: timezoneId)
    }

    /// 内置城市目录补全国家码（用于兼容旧数据缺失 country 字段）。
    nonisolated static func countryCode(cityEn: String, timezoneId: String) -> String {
        countryCodesByIdentity[CityIdentity.key(cityEn: cityEn, timezoneId: timezoneId)] ?? ""
    }

    /// 内置目录中为城市声明的默认工作周；未声明或数据非法时回退周一至周五。
    nonisolated static func defaultWorkdays(cityEn: String, timezoneId: String) -> Workweek {
        workdaysByIdentity[CityIdentity.key(cityEn: cityEn, timezoneId: timezoneId)] ?? .default
    }

    nonisolated static func defaultWorkdays(cityName: String?, timezoneId: String) -> Workweek {
        let matched = matchCity(cityName: cityName ?? "", timezoneId: timezoneId)
        return defaultWorkdays(cityEn: matched.en, timezoneId: timezoneId)
    }
}

enum CityError: Error, Equatable {
    case alreadyExists
    case notFound
    case invalidOrder
    case invalidWorkweek
    case databaseError(String)
    case storeUnavailable
}
