import Foundation

/// 与主 App 的 `ThemeMode` 保持相同 rawValue，避免 Widget 依赖主 App Model 文件。
nonisolated enum WidgetThemeMode: Int, Codable, Hashable {
    case system = 0
    case light = 1
    case dark = 2
}

nonisolated struct WidgetCitySnapshot: Hashable, Identifiable {
    let id: String
    let cityName: String
    let cityEn: String
    let customName: String?
    let countryCode: String
    let timezoneId: String
    let workStartMinutes: Int
    let workEndMinutes: Int
    let isLocal: Bool

    var workStartHour: Int { MinuteTime.hour(of: workStartMinutes) }
    var workEndHour: Int { MinuteTime.hour(of: workEndMinutes) }

    init(
        id: String,
        cityName: String,
        cityEn: String,
        customName: String? = nil,
        countryCode: String,
        timezoneId: String,
        workStartMinutes: Int,
        workEndMinutes: Int,
        isLocal: Bool
    ) {
        let hours = MinuteTime.sanitizedWorkHours(
            startMinutes: workStartMinutes,
            endMinutes: workEndMinutes
        )
        self.id = id
        self.cityName = cityName
        self.cityEn = cityEn
        self.customName = CityDisplay.normalizedCustomName(customName)
        self.countryCode = countryCode
        self.timezoneId = timezoneId
        self.workStartMinutes = hours.start
        self.workEndMinutes = hours.end
        self.isLocal = isLocal
    }

    /// 兼容旧调用：整点参数在构造时换算为分钟。
    init(
        id: String,
        cityName: String,
        cityEn: String,
        customName: String? = nil,
        countryCode: String,
        timezoneId: String,
        workStartHour: Int,
        workEndHour: Int,
        isLocal: Bool
    ) {
        self.init(
            id: id,
            cityName: cityName,
            cityEn: cityEn,
            customName: customName,
            countryCode: countryCode,
            timezoneId: timezoneId,
            workStartMinutes: workStartHour * MinuteTime.minutesPerHour,
            workEndMinutes: workEndHour * MinuteTime.minutesPerHour,
            isLocal: isLocal
        )
    }
}

extension WidgetCitySnapshot: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, cityName, cityEn, customName, countryCode, timezoneId, isLocal
        case workStartMinutes, workEndMinutes
        case workStartHour, workEndHour
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        let cityName = try c.decode(String.self, forKey: .cityName)
        let cityEn = try c.decode(String.self, forKey: .cityEn)
        let customName = try c.decodeIfPresent(String.self, forKey: .customName)
        let countryCode = try c.decode(String.self, forKey: .countryCode)
        let timezoneId = try c.decode(String.self, forKey: .timezoneId)
        let isLocal = try c.decode(Bool.self, forKey: .isLocal)
        let legacyStartHour = try c.decodeIfPresent(Int.self, forKey: .workStartHour) ?? 9
        let legacyEndHour = try c.decodeIfPresent(Int.self, forKey: .workEndHour) ?? 18
        let startMinutes = try c.decodeIfPresent(Int.self, forKey: .workStartMinutes)
            ?? legacyStartHour * MinuteTime.minutesPerHour
        let endMinutes = try c.decodeIfPresent(Int.self, forKey: .workEndMinutes)
            ?? legacyEndHour * MinuteTime.minutesPerHour

        self.init(
            id: id,
            cityName: cityName,
            cityEn: cityEn,
            customName: customName,
            countryCode: countryCode,
            timezoneId: timezoneId,
            workStartMinutes: startMinutes,
            workEndMinutes: endMinutes,
            isLocal: isLocal
        )
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(cityName, forKey: .cityName)
        try c.encode(cityEn, forKey: .cityEn)
        try c.encodeIfPresent(customName, forKey: .customName)
        try c.encode(countryCode, forKey: .countryCode)
        try c.encode(timezoneId, forKey: .timezoneId)
        try c.encode(isLocal, forKey: .isLocal)
        try c.encode(workStartMinutes, forKey: .workStartMinutes)
        try c.encode(workEndMinutes, forKey: .workEndMinutes)
        try c.encode(workStartHour, forKey: .workStartHour)
        try c.encode(workEndHour, forKey: .workEndHour)
    }
}

nonisolated struct WidgetSnapshot: Codable, Hashable {
    let cities: [WidgetCitySnapshot]
    let localTimezoneId: String
    /// true 表示 localTimezoneId 只是发布时快照，渲染时必须跟随设备当前时区。
    let usesSystemTimezone: Bool
    let use24Hour: Bool
    var themeMode: WidgetThemeMode?
    var widgetTheme: ThemeStyleConfiguration?
    let updatedAt: Date

    init(
        cities: [WidgetCitySnapshot],
        localTimezoneId: String,
        usesSystemTimezone: Bool = false,
        use24Hour: Bool,
        themeMode: WidgetThemeMode?,
        widgetTheme: ThemeStyleConfiguration?,
        updatedAt: Date
    ) {
        self.cities = cities
        self.localTimezoneId = localTimezoneId
        self.usesSystemTimezone = usesSystemTimezone
        self.use24Hour = use24Hour
        self.themeMode = themeMode
        self.widgetTheme = widgetTheme
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case cities
        case localTimezoneId
        case usesSystemTimezone
        case use24Hour
        case themeMode
        case widgetTheme
        case updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cities = try container.decode([WidgetCitySnapshot].self, forKey: .cities)
        localTimezoneId = try container.decode(String.self, forKey: .localTimezoneId)
        // 旧版本没有该字段：固定到已保存的时区，行为与升级前保持一致。
        usesSystemTimezone = try container.decodeIfPresent(
            Bool.self,
            forKey: .usesSystemTimezone
        ) ?? false
        use24Hour = try container.decode(Bool.self, forKey: .use24Hour)
        themeMode = try container.decodeIfPresent(WidgetThemeMode.self, forKey: .themeMode)
        widgetTheme = try container.decodeIfPresent(
            ThemeStyleConfiguration.self,
            forKey: .widgetTheme
        )
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cities, forKey: .cities)
        try container.encode(localTimezoneId, forKey: .localTimezoneId)
        try container.encode(usesSystemTimezone, forKey: .usesSystemTimezone)
        try container.encode(use24Hour, forKey: .use24Hour)
        try container.encodeIfPresent(themeMode, forKey: .themeMode)
        try container.encodeIfPresent(widgetTheme, forKey: .widgetTheme)
        try container.encode(updatedAt, forKey: .updatedAt)
    }
}

extension WidgetSnapshot {
    /// 内容是否等价：忽略 `updatedAt`。
    /// 时间戳每次发布都会变，但它不代表组件要展示的内容变化；用它比较会导致每次
    /// 打开设置/进后台都请求一次刷新，白耗 WidgetKit 的刷新配额。
    nonisolated func hasSameContent(as other: WidgetSnapshot) -> Bool {
        cities == other.cities
            && localTimezoneId == other.localTimezoneId
            && usesSystemTimezone == other.usesSystemTimezone
            && use24Hour == other.use24Hour
            && themeMode == other.themeMode
            && widgetTheme == other.widgetTheme
    }

    nonisolated func effectiveLocalTimezoneId(
        systemTimeZone: TimeZone = .autoupdatingCurrent
    ) -> String {
        usesSystemTimezone ? systemTimeZone.identifier : localTimezoneId
    }

    static func fallback(date: Date = Date()) -> WidgetSnapshot {
        let timezone = TimeZone.autoupdatingCurrent
        let rawName = timezone.identifier.split(separator: "/").last.map(String.init) ?? timezone.identifier
        let cityName = rawName.replacingOccurrences(of: "_", with: " ")
        let city = WidgetCitySnapshot(
            id: "local",
            cityName: cityName,
            cityEn: cityName,
            countryCode: "",
            timezoneId: timezone.identifier,
            workStartHour: 9,
            workEndHour: 18,
            isLocal: true
        )

        return WidgetSnapshot(
            cities: [city],
            localTimezoneId: timezone.identifier,
            usesSystemTimezone: true,
            use24Hour: true,
            themeMode: nil,
            widgetTheme: nil,
            updatedAt: date
        )
    }

    /// 没有共享数据时的快照（App 从未发布过 / App Group 不可用）。
    /// 与 `fallback(date:)` 的区别：这里**不含任何城市**，让组件明确显示「打开 App 添加城市」，
    /// 而不是伪装成一个真实城市，掩盖数据链路的问题。
    static func empty(
        use24Hour: Bool = true,
        localTimezoneId: String = TimeZone.autoupdatingCurrent.identifier,
        date: Date = Date()
    ) -> WidgetSnapshot {
        WidgetSnapshot(
            cities: [],
            localTimezoneId: localTimezoneId,
            usesSystemTimezone: true,
            use24Hour: use24Hour,
            themeMode: nil,
            widgetTheme: nil,
            updatedAt: date
        )
    }

    /// 占位与预览用示例快照：只在系统的占位（redacted）渲染和 Xcode/组件画廊预览里使用。
    /// 组件画廊在 App 还没发布过数据时读不到共享快照，若直接返回空快照，大尺寸预览会
    /// 空掉一大片、看起来像「没有数据」；给几个示例城市能让预览反映真实排版。
    static func sample(date: Date = Date()) -> WidgetSnapshot {
        let localTimezoneId = "Asia/Shanghai"
        let cities = [
            WidgetCitySnapshot(
                id: "sample.shanghai",
                cityName: "上海",
                cityEn: "Shanghai",
                countryCode: "CN",
                timezoneId: localTimezoneId,
                workStartHour: 9,
                workEndHour: 18,
                isLocal: true
            ),
            WidgetCitySnapshot(
                id: "sample.tokyo",
                cityName: "东京",
                cityEn: "Tokyo",
                countryCode: "JP",
                timezoneId: "Asia/Tokyo",
                workStartHour: 9,
                workEndHour: 18,
                isLocal: false
            ),
            WidgetCitySnapshot(
                id: "sample.newyork",
                cityName: "纽约",
                cityEn: "New York",
                countryCode: "US",
                timezoneId: "America/New_York",
                workStartHour: 9,
                workEndHour: 18,
                isLocal: false
            )
        ]

        return WidgetSnapshot(
            cities: cities,
            localTimezoneId: localTimezoneId,
            usesSystemTimezone: false,
            use24Hour: true,
            themeMode: nil,
            widgetTheme: nil,
            updatedAt: date
        )
    }
}
