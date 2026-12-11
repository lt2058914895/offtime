import Foundation

/// 与 App 内置语言对应的 Locale，避免各页面自行维护不一致的语言映射。
nonisolated enum AppLocalization {
    static var languageIdentifier: String {
        Bundle.main.preferredLocalizations.first ?? "en"
    }

    static var locale: Locale {
        locale(for: languageIdentifier)
    }

    static func locale(for languageIdentifier: String) -> Locale {
        if languageIdentifier.hasPrefix("zh") {
            return Locale(identifier: "zh_CN")
        }
        if languageIdentifier.hasPrefix("fr") {
            return Locale(identifier: "fr_FR")
        }
        if languageIdentifier.hasPrefix("ja") {
            return Locale(identifier: "ja_JP")
        }
        if languageIdentifier.hasPrefix("en") {
            return Locale(identifier: "en_US")
        }
        return Locale(identifier: languageIdentifier)
    }
}
