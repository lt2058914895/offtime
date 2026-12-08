import Foundation

/// 每周固定重复的工作日集合。
///
/// bit 0 为周一，bit 6 为周日，与 `cities.json` 的 ISO 星期编号保持一致。
nonisolated struct Workweek: OptionSet, Hashable, Codable, Sendable {
    let rawValue: Int

    static let monday = Workweek(rawValue: 1 << 0)
    static let tuesday = Workweek(rawValue: 1 << 1)
    static let wednesday = Workweek(rawValue: 1 << 2)
    static let thursday = Workweek(rawValue: 1 << 3)
    static let friday = Workweek(rawValue: 1 << 4)
    static let saturday = Workweek(rawValue: 1 << 5)
    static let sunday = Workweek(rawValue: 1 << 6)

    static let mondayToFriday: Workweek = [
        .monday, .tuesday, .wednesday, .thursday, .friday
    ]
    static let sundayToThursday: Workweek = [
        .sunday, .monday, .tuesday, .wednesday, .thursday
    ]
    static let mondayToSaturday: Workweek = [
        .monday, .tuesday, .wednesday, .thursday, .friday, .saturday
    ]
    static let everyDay: Workweek = [
        .monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday
    ]
    static let `default` = everyDay

    static let validRawValueMask = 0b1111111

    init(rawValue: Int) {
        self.rawValue = rawValue & Self.validRawValueMask
    }

    init(storedRawValue: Int?) {
        guard let storedRawValue,
              Self.isValidStoredRawValue(storedRawValue) else {
            self = .default
            return
        }
        self.init(rawValue: storedRawValue)
    }

    init?(isoDays: [Int]) {
        let uniqueDays = Set(isoDays)
        guard !uniqueDays.isEmpty,
              uniqueDays.allSatisfy({ (1...7).contains($0) }) else {
            return nil
        }

        var result: Workweek = []
        for day in uniqueDays {
            guard let weekday = WorkweekDay(isoWeekday: day) else { return nil }
            result.insert(weekday.workweek)
        }
        self = result
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(storedRawValue: try container.decode(Int.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    static func isValidStoredRawValue(_ rawValue: Int) -> Bool {
        rawValue > 0 && (rawValue & ~validRawValueMask) == 0
    }

    var orderedDays: [WorkweekDay] {
        WorkweekDay.allCases.filter { contains($0.workweek) }
    }

    var isoDays: [Int] {
        orderedDays.map(\.isoWeekday)
    }

    func contains(_ day: WorkweekDay) -> Bool {
        contains(day.workweek)
    }

    func contains(date: Date, timeZone: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let calendarWeekday = calendar.component(.weekday, from: date)
        guard let day = WorkweekDay(calendarWeekday: calendarWeekday) else {
            return false
        }
        return contains(day)
    }

    func isRestDay(date: Date, timeZone: TimeZone) -> Bool {
        !contains(date: date, timeZone: timeZone)
    }

    /// 收起状态下展示的本地化摘要，例如“周一至周五”或“周一、周三、周五”。
    var summary: String {
        summary(displayOrder: WeekdayDisplayOrder.days)
    }

    /// 使用指定的星期展示顺序生成摘要。
    ///
    /// 只影响摘要中的排列，工作日本身仍按固定的 ISO 顺序存储。
    func summary(displayOrder: [WorkweekDay]) -> String {
        switch self {
        case .mondayToFriday:
            return String(localized: "detail.workdays.preset.monFri")
        case .sundayToThursday:
            return String(localized: "detail.workdays.preset.sunThu")
        case .mondayToSaturday:
            return String(localized: "detail.workdays.preset.monSat")
        case .everyDay:
            return String(localized: "detail.workdays.preset.everyDay")
        default:
            return displayOrder
                .filter { contains($0) }
                .map(\.shortLocalizedName)
                .joined(separator: String(localized: "detail.workdays.separator"))
        }
    }
}

/// 一周在界面中的起始顺序。
///
/// 仅用于展示；`Workweek` 的 bitmask 与 ISO 顺序始终以周一为起点。
nonisolated enum WeekdayDisplayOrder {
    static var days: [WorkweekDay] {
        days(forFirstWeekday: Calendar.autoupdatingCurrent.firstWeekday)
    }

    static func days(forFirstWeekday firstWeekday: Int) -> [WorkweekDay] {
        guard (1...7).contains(firstWeekday) else {
            return WorkweekDay.allCases
        }

        let offset = (firstWeekday + 5) % 7
        let days = WorkweekDay.allCases
        return Array(days[offset...]) + Array(days[..<offset])
    }
}

nonisolated enum WorkweekDay: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case monday = 1
    case tuesday = 2
    case wednesday = 3
    case thursday = 4
    case friday = 5
    case saturday = 6
    case sunday = 7

    var id: Int { rawValue }
    var isoWeekday: Int { rawValue }

    var workweek: Workweek {
        switch self {
        case .monday: return .monday
        case .tuesday: return .tuesday
        case .wednesday: return .wednesday
        case .thursday: return .thursday
        case .friday: return .friday
        case .saturday: return .saturday
        case .sunday: return .sunday
        }
    }

    var shortLocalizedName: String {
        switch self {
        case .monday: return String(localized: "weekday.mon.short")
        case .tuesday: return String(localized: "weekday.tue.short")
        case .wednesday: return String(localized: "weekday.wed.short")
        case .thursday: return String(localized: "weekday.thu.short")
        case .friday: return String(localized: "weekday.fri.short")
        case .saturday: return String(localized: "weekday.sat.short")
        case .sunday: return String(localized: "weekday.sun.short")
        }
    }

    init?(isoWeekday: Int) {
        self.init(rawValue: isoWeekday)
    }

    /// `Calendar.weekday` 使用 1 = 周日、2 = 周一、……、7 = 周六。
    init?(calendarWeekday: Int) {
        guard (1...7).contains(calendarWeekday) else { return nil }
        let isoWeekday = calendarWeekday == 1 ? 7 : calendarWeekday - 1
        self.init(rawValue: isoWeekday)
    }
}

nonisolated enum WorkweekPreset: String, CaseIterable, Identifiable, Sendable {
    case mondayToFriday
    case sundayToThursday
    case mondayToSaturday
    case custom

    var id: String { rawValue }

    var workweek: Workweek? {
        switch self {
        case .mondayToFriday: return .mondayToFriday
        case .sundayToThursday: return .sundayToThursday
        case .mondayToSaturday: return .mondayToSaturday
        case .custom: return nil
        }
    }

    var title: String {
        switch self {
        case .mondayToFriday: return String(localized: "detail.workdays.preset.monFri")
        case .sundayToThursday: return String(localized: "detail.workdays.preset.sunThu")
        case .mondayToSaturday: return String(localized: "detail.workdays.preset.monSat")
        case .custom: return String(localized: "detail.workdays.custom")
        }
    }

    static func matching(_ workweek: Workweek) -> WorkweekPreset {
        allCases.first { $0.workweek == workweek } ?? .custom
    }
}
