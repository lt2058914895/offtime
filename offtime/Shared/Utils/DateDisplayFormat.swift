import Foundation

/// 用户可见的日期统一使用斜杠分隔的数字年月日，不随中英文环境切换格式。
enum DateDisplayFormat {
    static let yearMonthDay = "yyyy/MM/dd"
    static let yearMonthDayAndTime = "yyyy/MM/dd HH:mm"

    private static let formatterCache = NSCache<NSString, DateFormatter>()
    private static var appLocale: Locale {
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        return language.hasPrefix("zh")
            ? Locale(identifier: "zh_CN")
            : Locale(identifier: "en_US")
    }

    static func date(_ date: Date, timezone: TimeZone) -> String {
        let cacheKey = timezone.identifier as NSString
        if let formatter = formatterCache.object(forKey: cacheKey) {
            return formatter.string(from: date)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timezone
        formatter.dateFormat = yearMonthDay
        formatterCache.setObject(formatter, forKey: cacheKey)
        return formatter.string(from: date)
    }

    /// 星期按 App 语言展示紧凑格式，例如“周三”或“Wed”。
    static func weekday(
        _ date: Date,
        timezone: TimeZone,
        locale: Locale = appLocale
    ) -> String {
        localizedWeekday(date, timezone: timezone, locale: locale)
    }

    static func dateWithWeekday(
        _ date: Date,
        timezone: TimeZone,
        locale: Locale = appLocale
    ) -> String {
        "\(self.date(date, timezone: timezone)) \(weekday(date, timezone: timezone, locale: locale))"
            .trimmingCharacters(in: .whitespaces)
    }

    /// 按当前 App 语言展示紧凑星期，用于工作日摘要和提醒跳过状态。
    static func localizedWeekday(
        _ date: Date,
        timezone: TimeZone,
        locale: Locale = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timezone
        formatter.dateFormat = "EEE"
        return formatter.string(from: date)
    }

    /// “下一个可联系时间”共享格式：今天只显示时间，未来日期显示真实星期/日期。
    static func relativeDateTime(
        _ date: Date,
        relativeTo referenceDate: Date,
        timezone: TimeZone,
        use24Hour: Bool? = nil,
        locale: Locale = .current
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = timezone

        let referenceDay = calendar.startOfDay(for: referenceDate)
        let targetDay = calendar.startOfDay(for: date)
        let dayDifference = calendar.dateComponents([.day], from: referenceDay, to: targetDay).day ?? 0

        let timeFormatter = DateFormatter()
        timeFormatter.locale = locale
        timeFormatter.timeZone = timezone
        if let use24Hour {
            timeFormatter.dateFormat = use24Hour ? "HH:mm" : "h:mm a"
        } else {
            timeFormatter.dateFormat = DateFormatter.dateFormat(
                fromTemplate: "jmm",
                options: 0,
                locale: locale
            ) ?? "HH:mm"
        }
        let timeText = timeFormatter.string(from: date)

        if dayDifference == 0 {
            return timeText
        }

        let weekdayText = localizedWeekday(date, timezone: timezone, locale: locale)
        if abs(dayDifference) <= 6 {
            return "\(weekdayText) \(timeText)"
        }
        return "\(self.date(date, timezone: timezone)) \(weekdayText) \(timeText)"
    }

    /// 会议时间范围。日期始终使用开始日，结束时间跨天时增加相对日标记。
    static func timeRange(
        start: Date,
        end: Date,
        timezone: TimeZone,
        use24Hour: Bool? = nil,
        locale: Locale = .current
    ) -> String {
        let format: String
        if let use24Hour {
            format = use24Hour ? "HH:mm" : "h:mm a"
        } else {
            format = DateFormatter.dateFormat(
                fromTemplate: "jmm",
                options: 0,
                locale: locale
            ) ?? "HH:mm"
        }

        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timezone
        formatter.dateFormat = format

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        let startDay = calendar.startOfDay(for: start)
        let endDay = calendar.startOfDay(for: end)
        let dayOffset = calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 0
        let endText = formatter.string(from: end)

        guard dayOffset > 0 else {
            return "\(formatter.string(from: start))–\(endText)"
        }

        let marker: String
        let isChinese = locale.language.languageCode?.identifier == "zh"
        if dayOffset == 1 {
            marker = isChinese ? "次日" : "next day"
        } else {
            marker = isChinese ? "\(dayOffset)天后" : "\(dayOffset) days later"
        }
        return "\(formatter.string(from: start))–\(marker) \(endText)"
    }
}
