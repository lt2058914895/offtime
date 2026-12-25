import Foundation

/// 城市唯一身份标识：用于城市目录与「已添加城市列表」的准确去重。
/// 身份键 = 「规范化英文名 + IANA 时区」；中文名仅作展示，不参与判重，
/// 因此同名不同城（如 福州/抚州）不会被误判，同城不同译名（如 金奈/钦奈）也能被识别。
nonisolated enum CityIdentity {
    /// 历史/跨语言同义词 → 规范英文名（归一化后再映射）
    static let aliases: [String: String] = [
        "madras": "chennai",
        "bombay": "mumbai",
        "calcutta": "kolkata",
        "peking": "beijing",
        "rangoon": "yangon",
        "saigon": "hochiminhcity",
        "canton": "guangzhou",
    ]

    /// 规范化英文名：小写、去变音符、仅保留字母数字
    static func normalizedEnglishName(_ name: String) -> String {
        let folded = name.folding(
            options: [.diacriticInsensitive, .caseInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        let base = folded
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
        return aliases[base] ?? base
    }

    /// 稳定身份键：normalizedEn|timezoneId
    static func key(cityEn: String, timezoneId: String) -> String {
        "\(normalizedEnglishName(cityEn))|\(timezoneId)"
    }

    /// 判断两条城市信息是否指向同一座城市。优先使用英文名身份键；
    /// 旧设置缺少英文名时回退到中文名 + 时区。
    nonisolated static func isSameCity(
        cityName: String,
        cityEn: String,
        timezoneId: String,
        otherCityName: String?,
        otherCityEn: String?,
        otherTimezoneId: String?
    ) -> Bool {
        guard timezoneId == otherTimezoneId else { return false }
        if let otherCityEn, !otherCityEn.isEmpty {
            return normalizedEnglishName(cityEn) == normalizedEnglishName(otherCityEn)
        }
        if let otherCityName, !otherCityName.isEmpty {
            return cityName == otherCityName
        }
        return false
    }
}

/// 城市名本地化显示工具：根据 App 当前语言动态选择主/副显示名。
/// 中文环境 → cityName 为主、cityEn 为副；非中文环境 → cityEn 为主、cityName 为副。
enum CityDisplay {
    static let maxCustomNameLength = 30

    /// App 实际使用的本地化语言是否为中文。
    /// 进程内只解析一次：`preferredLocalizations` 每次都要访问 bundle，
    /// 小组件渲染大尺寸时一行会调用两次（主名 + 副名），6 行就是十几次。
    static let isChineseLocale: Bool = AppLocalization.languageIdentifier.hasPrefix("zh")

    /// 自定义称呼只保留单行文本：折叠连续空白，并限制最多 30 个字符。
    nonisolated static func normalizedCustomName(_ value: String?) -> String? {
        guard let value else { return nil }
        let collapsed = value
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        return String(collapsed.prefix(maxCustomNameLength))
    }

    /// 主显示名：有自定义称呼时以称呼为主，否则按当前语言显示真实城市名。
    static func primaryName(
        cityName: String,
        cityEn: String,
        customName: String? = nil
    ) -> String {
        if let customName = normalizedCustomName(customName) {
            return customName
        }
        return isChineseLocale ? cityName : cityEn
    }

    /// 副显示名：有自定义称呼时展示真实城市名；否则沿用中英文环境规则。
    static func secondaryName(
        cityName: String,
        cityEn: String,
        customName: String? = nil
    ) -> String? {
        if let customName = normalizedCustomName(customName) {
            let realName = isChineseLocale ? cityName : cityEn
            return realName == customName ? nil : realName
        }
        guard isChineseLocale, cityName != cityEn else { return nil }
        return cityEn
    }

    /// 需要同时识别记录和真实城市的场景，例如参与者、分享与导出。
    static func combinedName(
        cityName: String,
        cityEn: String,
        customName: String? = nil
    ) -> String {
        guard let customName = normalizedCustomName(customName) else {
            return primaryName(cityName: cityName, cityEn: cityEn)
        }
        let realName = isChineseLocale ? cityName : cityEn
        guard realName != customName else { return customName }
        return "\(customName) · \(realName)"
    }
}

enum CountryDisplay {
    static func flagEmoji(for countryCode: String) -> String {
        let upper = countryCode.uppercased()
        guard upper.count == 2, upper.allSatisfy({ $0.isASCII && $0.isLetter }) else {
            return "🌐"
        }
        let base: UInt32 = 127397
        return upper.unicodeScalars
            .compactMap { UnicodeScalar(base + $0.value) }
            .reduce(into: "") { result, scalar in
                result.unicodeScalars.append(scalar)
            }
    }

    static func name(for countryCode: String) -> String {
        guard countryCode.count == 2 else { return "" }
        return AppLocalization.locale.localizedString(forRegionCode: countryCode) ?? ""
    }
}
