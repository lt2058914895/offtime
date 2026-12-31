import Foundation
import SwiftData

/// SwiftData 持久化模型：用户添加的城市时钟
@Model
final class CityModel {
    var id: UUID = UUID()
    var cityName: String = ""
    var cityEn: String = ""
    /// 用户为这条城市记录设置的单行称呼；真实城市名仍用于城市身份与时区。
    var customName: String? = nil
    var timezoneId: String = ""
    var country: String = ""
    var sortIndex: Int = 0
    /// 旧版整点字段：保留写入，供旧版本回退读取；新逻辑只读取分钟字段。
    var workStartHour: Int = 8
    var workEndHour: Int = 22
    var localWorkStart: Int = 8
    var localWorkEnd: Int = 22
    /// 分钟制工作时段（距离当天 00:00 的分钟数）。为兼容旧库，缺失时回退到整点字段。
    var workStartMinutes: Int? = nil
    var workEndMinutes: Int? = nil
    var localWorkStartMinutes: Int? = nil
    var localWorkEndMinutes: Int? = nil
    /// 目标城市每周工作日。缺失或非法时回退每天。
    var workdayMaskRaw: Int? = nil
    var updatedAt: Date = Date()
    
    init(
        id: UUID = UUID(),
        cityName: String,
        cityEn: String,
        customName: String? = nil,
        timezoneId: String,
        country: String = "",
        sortIndex: Int = 0,
        workStartHour: Int = 8,
        workEndHour: Int = 22,
        localWorkStart: Int = 8,
        localWorkEnd: Int = 22,
        workStartMinutes: Int? = nil,
        workEndMinutes: Int? = nil,
        localWorkStartMinutes: Int? = nil,
        localWorkEndMinutes: Int? = nil,
        workdayMaskRaw: Int? = nil,
        updatedAt: Date = Date()
    ) {
        let targetHours = MinuteTime.sanitizedWorkHours(
            startMinutes: workStartMinutes ?? workStartHour * MinuteTime.minutesPerHour,
            endMinutes: workEndMinutes ?? workEndHour * MinuteTime.minutesPerHour
        )
        let currentHours = MinuteTime.sanitizedWorkHours(
            startMinutes: localWorkStartMinutes ?? localWorkStart * MinuteTime.minutesPerHour,
            endMinutes: localWorkEndMinutes ?? localWorkEnd * MinuteTime.minutesPerHour
        )
        let resolvedWorkdayMaskRaw: Int?
        if let workdayMaskRaw,
           !Workweek.isValidStoredRawValue(workdayMaskRaw) {
            resolvedWorkdayMaskRaw = Workweek.everyDay.rawValue
        } else {
            resolvedWorkdayMaskRaw = workdayMaskRaw
        }

        self.id = id
        self.cityName = cityName
        self.cityEn = cityEn
        self.customName = CityDisplay.normalizedCustomName(customName)
        self.timezoneId = timezoneId
        self.country = country
        self.sortIndex = sortIndex
        self.workStartHour = MinuteTime.hour(of: targetHours.start)
        self.workEndHour = MinuteTime.hour(of: targetHours.end)
        self.localWorkStart = MinuteTime.hour(of: currentHours.start)
        self.localWorkEnd = MinuteTime.hour(of: currentHours.end)
        self.workStartMinutes = targetHours.start
        self.workEndMinutes = targetHours.end
        self.localWorkStartMinutes = currentHours.start
        self.localWorkEndMinutes = currentHours.end
        self.workdayMaskRaw = resolvedWorkdayMaskRaw
        self.updatedAt = updatedAt
    }
}

// MARK: - 城市工作时段

extension CityModel {
    /// 目标城市工作时段。分钟字段缺失时（旧版本数据）回退到整点字段。
    var workHours: WorkHours {
        let fallbackStart = workStartHour * MinuteTime.minutesPerHour
        let fallbackEnd = workEndHour * MinuteTime.minutesPerHour
        return WorkHours(
            startMinutes: workStartMinutes ?? fallbackStart,
            endMinutes: workEndMinutes ?? fallbackEnd
        ).sanitized()
    }

    /// 当前城市工作时段。分钟字段缺失时（旧版本数据）回退到整点字段。
    var localWorkHours: WorkHours {
        let fallbackStart = localWorkStart * MinuteTime.minutesPerHour
        let fallbackEnd = localWorkEnd * MinuteTime.minutesPerHour
        return WorkHours(
            startMinutes: localWorkStartMinutes ?? fallbackStart,
            endMinutes: localWorkEndMinutes ?? fallbackEnd
        ).sanitized()
    }

    /// 目标城市每周工作日。旧数据或非法值回退每天。
    var workdays: Workweek {
        Workweek(storedRawValue: workdayMaskRaw)
    }

    func updateWorkHours(_ hours: WorkHours) {
        let sanitized = hours.sanitized()
        workStartMinutes = sanitized.startMinutes
        workEndMinutes = sanitized.endMinutes
        workStartHour = MinuteTime.hour(of: sanitized.startMinutes)
        workEndHour = MinuteTime.hour(of: sanitized.endMinutes)
    }

    func updateLocalWorkHours(_ hours: WorkHours) {
        let sanitized = hours.sanitized()
        localWorkStartMinutes = sanitized.startMinutes
        localWorkEndMinutes = sanitized.endMinutes
        localWorkStart = MinuteTime.hour(of: sanitized.startMinutes)
        localWorkEnd = MinuteTime.hour(of: sanitized.endMinutes)
    }

    @discardableResult
    func updateWorkdays(_ workweek: Workweek) -> Bool {
        guard Workweek.isValidStoredRawValue(workweek.rawValue) else {
            return false
        }
        workdayMaskRaw = workweek.rawValue
        return true
    }

    /// 把旧数据中的整点字段补写成分钟字段。返回是否发生了修改。
    @discardableResult
    func migrateLegacyWorkHoursIfNeeded() -> Bool {
        let targetHours = workHours
        let currentHours = localWorkHours
        guard workStartMinutes == nil
            || workEndMinutes == nil
            || localWorkStartMinutes == nil
            || localWorkEndMinutes == nil else {
            return false
        }

        updateWorkHours(targetHours)
        updateLocalWorkHours(currentHours)
        return true
    }

    /// 旧库没有工作日字段时补写每天，与当前产品默认值保持一致。
    @discardableResult
    func migrateLegacyWorkdaysIfNeeded() -> Bool {
        guard !Workweek.isValidStoredRawValue(workdayMaskRaw ?? 0) else {
            return false
        }
        workdayMaskRaw = Workweek.everyDay.rawValue
        return true
    }
}

// MARK: - 已创建的日程

enum MeetingScheduleSource: String, Codable {
    case systemCalendar
    case inAppReminder

    var displayName: String {
        switch self {
        case .systemCalendar:
            return String(localized: "schedule.source.systemCalendar")
        case .inAppReminder:
            return String(localized: "schedule.source.inAppReminder")
        }
    }
}

/// SwiftData 持久化模型：用户从多城联系创建的日程索引。
@Model
final class MeetingModel {
    var id: UUID = UUID()
    var startDate: Date = Date()
    var durationMinutes: Int = 60
    var localTimezoneId: String = ""
    var participantNames: [String] = []
    var participantEnNames: [String] = []
    var participantTimezoneIds: [String]? = nil
    /// 与参与者数组一一对应的自定义称呼；nil 或缺失项表示使用真实城市名。
    var participantCustomNames: [String]? = nil
    /// 与参与者数组一一对应的本地城市标记；旧记录缺失时按首位参与者兼容推断。
    var participantLocalFlags: [Bool]? = nil
    var createdAt: Date = Date()
    var title: String? = nil
    var notes: String? = nil
    var reminderLeadTimeMinutes: Int? = nil
    var scheduleSourceRaw: String? = "inAppReminder"
    /// 设备本地通知状态不再作为同步事实数据；保留字段仅用于旧库迁移。
    var notificationIdentifier: String? = nil
    var calendarIntegrationKey: String? = nil
    /// 周/双周重复频率的原始值；为空表示单次日程。
    var recurrenceFrequencyRaw: String? = nil
    /// 重复规则固定采用的 IANA 时区，用于跨夏令时保持同一当地时间。
    var recurrenceAnchorTimezoneId: String? = nil
    /// 重复结束日（按开始时区当天的最后一刻保存）；为空表示无限重复。
    var recurrenceEndDate: Date? = nil
    var updatedAt: Date = Date()

    init(
        id: UUID = UUID(),
        startDate: Date,
        durationMinutes: Int,
        localTimezoneId: String,
        participantNames: [String],
        participantEnNames: [String] = [],
        participantTimezoneIds: [String]? = nil,
        participantCustomNames: [String]? = nil,
        participantLocalFlags: [Bool]? = nil,
        createdAt: Date = Date(),
        title: String? = nil,
        notes: String? = nil,
        reminderLeadTimeMinutes: Int? = nil,
        scheduleSource: MeetingScheduleSource = .inAppReminder,
        notificationIdentifier: String? = nil,
        calendarIntegrationKey: String? = nil,
        recurrence: MeetingRecurrence? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.startDate = startDate
        self.durationMinutes = durationMinutes
        self.localTimezoneId = localTimezoneId
        self.participantNames = participantNames
        self.participantEnNames = participantEnNames
        self.participantTimezoneIds = participantTimezoneIds
        self.participantCustomNames = participantCustomNames
        self.participantLocalFlags = participantLocalFlags
        self.createdAt = createdAt
        self.title = title
        self.notes = notes
        self.reminderLeadTimeMinutes = reminderLeadTimeMinutes
        self.scheduleSourceRaw = scheduleSource.rawValue
        self.notificationIdentifier = notificationIdentifier
        self.calendarIntegrationKey = calendarIntegrationKey
        let normalizedRecurrence = recurrence?.frequency == MeetingRecurrenceFrequency.none
            ? nil
            : recurrence
        self.recurrenceFrequencyRaw = normalizedRecurrence?.frequency.rawValue
        self.recurrenceAnchorTimezoneId = normalizedRecurrence?.anchorTimezoneId
        self.recurrenceEndDate = normalizedRecurrence?.endDate
        self.updatedAt = updatedAt
    }

    var scheduleSource: MeetingScheduleSource {
        get {
            scheduleSourceRaw.flatMap(MeetingScheduleSource.init(rawValue:)) ?? .inAppReminder
        }
        set {
            scheduleSourceRaw = newValue.rawValue
        }
    }

    var recurrence: MeetingRecurrence? {
        get {
            guard let recurrenceFrequencyRaw,
                  let frequency = MeetingRecurrenceFrequency(rawValue: recurrenceFrequencyRaw),
                  frequency != .none else {
                return nil
            }
            return MeetingRecurrence(
                frequency: frequency,
                anchorTimezoneId: recurrenceAnchorTimezoneId ?? localTimezoneId,
                endDate: recurrenceEndDate
            )
        }
        set {
            let normalized = newValue?.frequency == MeetingRecurrenceFrequency.none
                ? nil
                : newValue
            recurrenceFrequencyRaw = normalized?.frequency.rawValue
            recurrenceAnchorTimezoneId = normalized?.anchorTimezoneId
            recurrenceEndDate = normalized?.endDate
        }
    }

    func participantCustomName(at index: Int) -> String? {
        guard let participantCustomNames,
              participantCustomNames.indices.contains(index) else {
            return nil
        }
        return CityDisplay.normalizedCustomName(participantCustomNames[index])
    }

    func isLocalParticipant(at index: Int) -> Bool {
        guard participantNames.indices.contains(index) else { return false }
        if let participantLocalFlags,
           participantLocalFlags.count == participantNames.count {
            return participantLocalFlags[index]
        }
        return index == 0 &&
            participantTimezoneIds?.first == localTimezoneId
    }

    func nextOccurrence(after date: Date) -> Date? {
        MeetingRecurrenceCalculator.nextOccurrence(
            startDate: startDate,
            durationMinutes: durationMinutes,
            recurrence: recurrence,
            after: date
        )
    }

    func lastFinishedOccurrence(before date: Date) -> Date? {
        MeetingRecurrenceCalculator.lastFinishedOccurrence(
            startDate: startDate,
            durationMinutes: durationMinutes,
            recurrence: recurrence,
            before: date
        )
    }
}

// MARK: - 城市提醒

/// 提醒在哪些城市的工作日触发。具体星期由各城市的工作周配置决定。
nonisolated enum CityReminderWeekdayPolicy: String, CaseIterable, Codable, Identifiable, Sendable {
    case bothCities
    case targetCity
    case currentCity
    case everyDay

    var id: String { rawValue }

    var requiresWeekdayFiltering: Bool {
        self != .everyDay
    }

    var includesCurrentCity: Bool {
        self == .bothCities || self == .currentCity
    }

    var includesTargetCity: Bool {
        self == .bothCities || self == .targetCity
    }

    var legacyWeekdaysOnly: Bool {
        requiresWeekdayFiltering
    }

    init(legacyWeekdaysOnly: Bool) {
        self = legacyWeekdaysOnly ? .bothCities : .everyDay
    }
}

/// SwiftData 持久化模型：城市可联系时段提醒。
/// 通知中心是调度通道，这里才是提醒列表和启动补偿的事实来源。
@Model
final class ReminderModel {
    var id: UUID = UUID()
    var cityID: UUID = UUID()
    var cityName: String = ""
    var timezoneId: String = ""
    var hour: Int = 0
    var minute: Int = 0
    /// 兼容旧版本数据；新版本使用 weekdayPolicyRaw 区分四种重复规则。
    var weekdaysOnly: Bool = false
    var weekdayPolicyRaw: String? = nil
    var targetTimezoneId: String = ""
    var targetHour: Int = 0
    var targetMinute: Int = 0
    var isPaused: Bool = false
    var triggerCityName: String? = nil
    var triggerCityEn: String? = nil
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(
        id: UUID = UUID(),
        cityID: UUID,
        cityName: String,
        timezoneId: String,
        hour: Int,
        minute: Int,
        weekdayPolicy: CityReminderWeekdayPolicy,
        targetTimezoneId: String,
        targetHour: Int,
        targetMinute: Int,
        isPaused: Bool = false,
        triggerCityName: String? = nil,
        triggerCityEn: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.cityID = cityID
        self.cityName = cityName
        self.timezoneId = timezoneId
        self.hour = hour
        self.minute = minute
        self.weekdaysOnly = weekdayPolicy.legacyWeekdaysOnly
        self.weekdayPolicyRaw = weekdayPolicy.rawValue
        self.targetTimezoneId = targetTimezoneId
        self.targetHour = targetHour
        self.targetMinute = targetMinute
        self.isPaused = isPaused
        self.triggerCityName = triggerCityName
        self.triggerCityEn = triggerCityEn
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

extension ReminderModel {
    /// 旧数据没有 weekdayPolicyRaw 时，根据原来的 Bool 安全回退。
    var weekdayPolicy: CityReminderWeekdayPolicy {
        weekdayPolicyRaw.flatMap(CityReminderWeekdayPolicy.init(rawValue:))
            ?? CityReminderWeekdayPolicy(legacyWeekdaysOnly: weekdaysOnly)
    }

    func toGroup() -> CityReminderGroup {
        CityReminderGroup(
            id: id.uuidString,
            cityID: cityID,
            cityName: cityName,
            timezoneId: timezoneId,
            hour: hour,
            minute: minute,
            weekdayPolicy: weekdayPolicy,
            targetTimezoneId: targetTimezoneId,
            targetHour: targetHour,
            targetMinute: targetMinute,
            isPaused: isPaused,
            triggerCityName: triggerCityName,
            triggerCityEn: triggerCityEn
        )
    }
}

/// SwiftData 持久化模型：多城联系页保存的常用参与者组合。
/// 只保存名称、成员 ID 与排序；日期、计算结果和日程均在使用时生成。
@Model
final class MeetingParticipantGroupModel {
    var id: UUID = UUID()
    var name: String = ""
    var memberIDs: [String] = []
    var sortIndex: Int = 0
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(
        id: UUID = UUID(),
        name: String,
        memberIDs: [String],
        sortIndex: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.memberIDs = memberIDs
        self.sortIndex = sortIndex
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - 其他值类型（与 SwiftData 无关，保持不变）

enum ViewState: Equatable {
    case idle
    case loading
    case failure(String)
}

nonisolated enum CurrentLocation: Equatable, Sendable {
    case systemTimezone(String)
    case city(name: String, en: String, timezoneId: String)

    var timezoneId: String {
        switch self {
        case .systemTimezone(let timezoneId):
            return timezoneId
        case .city(_, _, let timezoneId):
            return timezoneId
        }
    }

    var cityNames: (name: String, en: String)? {
        guard case .city(let name, let en, _) = self else { return nil }
        return (name, en)
    }

    static func systemTimezoneName(for timezoneId: String) -> String {
        guard let timezone = TimeZone(identifier: timezoneId) else {
            return timezoneId
        }
        let locale = AppLocalization.locale
        return timezone.localizedName(for: .generic, locale: locale)
            ?? timezone.localizedName(for: .shortGeneric, locale: locale)
            ?? timezone.localizedName(for: .standard, locale: locale)
            ?? timezoneId
    }

    static func utcOffsetText(for timezoneId: String) -> String {
        guard let timezone = TimeZone(identifier: timezoneId) else {
            return timezoneId
        }
        let seconds = timezone.secondsFromGMT()
        let sign = seconds < 0 ? "-" : "+"
        let absoluteSeconds = abs(seconds)
        let hours = absoluteSeconds / 3600
        let minutes = (absoluteSeconds % 3600) / 60
        if minutes == 0 {
            return "UTC\(sign)\(hours)"
        }
        return String(format: "UTC%@%d:%02d", sign, hours, minutes)
    }
}

nonisolated enum StoredCurrentLocation: Codable, Equatable, Sendable {
    case systemTimezone
    case city(name: String, en: String, timezoneId: String)
}

struct AppSettings: Equatable, Codable {
    var use24Hour: Bool
    var themeMode: ThemeMode
    var widgetCustomTheme: ThemeStyleConfiguration
    var currentCityTimezoneId: String?
    var currentCityName: String?
    var currentCityEn: String?
    /// 我的每日工作时间（距离当天 00:00 的分钟数），对所有城市比较全局生效。
    var localWorkStartMinutes: Int
    var localWorkEndMinutes: Int
    /// 当前城市全局每周工作日。bit 0 = 周一，bit 6 = 周日。
    var localWorkdayMask: Int
}

extension AppSettings {
    nonisolated static let localWorkdayDefaultsKey = "settings_localWorkdayMask"
    nonisolated static let localWorkStartDefaultsKey = "settings_localWorkStartMinutes"
    nonisolated static let localWorkEndDefaultsKey = "settings_localWorkEndMinutes"
    nonisolated static let localWorkHoursMigrationDefaultsKey = "settings_localWorkHoursMigrated"

    static let defaults = AppSettings(
        use24Hour: Locale.systemUses24Hour,
        themeMode: .system,
        widgetCustomTheme: .default,
        currentCityTimezoneId: nil,
        currentCityName: nil,
        currentCityEn: nil,
        localWorkStartMinutes: MinuteTime.defaultWorkStartMinutes,
        localWorkEndMinutes: MinuteTime.defaultWorkEndMinutes,
        localWorkdayMask: Workweek.everyDay.rawValue
    )

    var currentLocation: CurrentLocation {
        let timezoneId = currentCityTimezoneId ?? TimeZone.autoupdatingCurrent.identifier
        guard let name = currentCityName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else {
            return .systemTimezone(timezoneId)
        }
        let en = currentCityEn?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedEn = en.flatMap { $0.isEmpty ? nil : $0 } ?? name
        return .city(
            name: name,
            en: resolvedEn,
            timezoneId: timezoneId
        )
    }

    var storedCurrentLocation: StoredCurrentLocation {
        guard let timezoneId = currentCityTimezoneId,
              let name = currentCityName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty,
              TimeZone(identifier: timezoneId) != nil else {
            return .systemTimezone
        }
        let en = currentCityEn?.trimmingCharacters(in: .whitespacesAndNewlines)
        return .city(
            name: name,
            en: en.flatMap { $0.isEmpty ? nil : $0 } ?? name,
            timezoneId: timezoneId
        )
    }

    mutating func applyCurrentLocation(_ location: StoredCurrentLocation) {
        switch location {
        case .systemTimezone:
            currentCityTimezoneId = nil
            currentCityName = nil
            currentCityEn = nil
        case .city(let name, let en, let timezoneId):
            currentCityTimezoneId = timezoneId
            currentCityName = name
            currentCityEn = en
        }
    }

    var localWorkHours: WorkHours {
        get {
            WorkHours(
                startMinutes: localWorkStartMinutes,
                endMinutes: localWorkEndMinutes
            ).sanitized()
        }
        set {
            let sanitized = newValue.sanitized()
            localWorkStartMinutes = sanitized.startMinutes
            localWorkEndMinutes = sanitized.endMinutes
        }
    }

    var localWorkdays: Workweek {
        get { Workweek(storedRawValue: localWorkdayMask) }
        set {
            guard Workweek.isValidStoredRawValue(newValue.rawValue) else { return }
            localWorkdayMask = newValue.rawValue
        }
    }

    nonisolated static var storedLocalWorkdays: Workweek {
        let rawValue = UserDefaults.standard.object(forKey: localWorkdayDefaultsKey) as? Int
        return Workweek(storedRawValue: rawValue)
    }

    nonisolated static var storedLocalWorkHours: WorkHours {
        let defaults = UserDefaults.standard
        guard let startMinutes = defaults.object(forKey: localWorkStartDefaultsKey) as? Int,
              let endMinutes = defaults.object(forKey: localWorkEndDefaultsKey) as? Int else {
            return WorkHours(
                startMinutes: MinuteTime.defaultWorkStartMinutes,
                endMinutes: MinuteTime.defaultWorkEndMinutes
            )
        }
        return WorkHours(startMinutes: startMinutes, endMinutes: endMinutes).sanitized()
    }
}

enum ThemeMode: Int, Equatable, CaseIterable, Codable, Identifiable {
    var id: Int { rawValue }
    case system = 0
    case light = 1
    case dark = 2

    var displayName: String {
        switch self {
        case .system: return String(localized: "theme.system")
        case .light: return String(localized: "theme.light")
        case .dark: return String(localized: "theme.dark")
        }
    }
}

enum AppTab: Hashable {
    case clock
    case meeting
    case converter
    case settings
}

enum AppRoute: Hashable {
    case cityPicker
    case citySelector
    case icloudSync
    case addWidgetGuide
    case contactPage
    case customTheme
    case reminderSound
    case localWorkHours
    case cityDetail(UUID)
    case reminderList
}

nonisolated struct CitySuggestion: Equatable, Identifiable, Codable, Sendable {
    let id: String
    let cityName: String
    let cityEn: String
    let timezoneId: String
    let country: String
    let continent: String
    /// 离线预生成的无音调拼音检索键，缺失时由客户端回退计算。
    let pinyin: String?
    /// 可选的一级行政区信息，用于同名城市消歧与地区搜索。
    let regionName: String?
    let regionEn: String?
    /// 可选搜索别名，不直接作为主显示名。
    let aliases: [String]?
    /// 可选目录默认工作日，ISO 编号：1 = 周一，7 = 周日。
    let workdays: [Int]?

    init(
        id: String,
        cityName: String,
        cityEn: String,
        timezoneId: String,
        country: String,
        continent: String,
        pinyin: String? = nil,
        regionName: String? = nil,
        regionEn: String? = nil,
        aliases: [String]? = nil,
        workdays: [Int]? = nil
    ) {
        self.id = id
        self.cityName = cityName
        self.cityEn = cityEn
        self.timezoneId = timezoneId
        self.country = country
        self.continent = continent
        self.pinyin = pinyin
        self.regionName = regionName
        self.regionEn = regionEn
        self.aliases = aliases
        self.workdays = workdays
    }

    enum CodingKeys: String, CodingKey {
        case id, cityName, cityEn, timezoneId, country, continent
        case pinyin, regionName, regionEn, aliases, workdays
    }

    /// 兼容旧数据：country 是后新增字段，旧数据中缺失时回退为空字符串，
    /// 避免整体解码失败导致卡片空白。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        cityName = try container.decode(String.self, forKey: .cityName)
        cityEn = try container.decode(String.self, forKey: .cityEn)
        timezoneId = try container.decode(String.self, forKey: .timezoneId)
        country = try container.decodeIfPresent(String.self, forKey: .country) ?? ""
        continent = try container.decode(String.self, forKey: .continent)
        pinyin = try container.decodeIfPresent(String.self, forKey: .pinyin)
        regionName = try container.decodeIfPresent(String.self, forKey: .regionName)
        regionEn = try container.decodeIfPresent(String.self, forKey: .regionEn)
        aliases = try container.decodeIfPresent([String].self, forKey: .aliases)
        workdays = try container.decodeIfPresent([Int].self, forKey: .workdays)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(cityName, forKey: .cityName)
        try container.encode(cityEn, forKey: .cityEn)
        try container.encode(timezoneId, forKey: .timezoneId)
        try container.encode(country, forKey: .country)
        try container.encode(continent, forKey: .continent)
        try container.encodeIfPresent(pinyin, forKey: .pinyin)
        try container.encodeIfPresent(regionName, forKey: .regionName)
        try container.encodeIfPresent(regionEn, forKey: .regionEn)
        try container.encodeIfPresent(aliases, forKey: .aliases)
        try container.encodeIfPresent(workdays, forKey: .workdays)
    }
}

nonisolated struct CountryGroup: Equatable, Identifiable, Sendable {
    let code: String
    let name: String
    let indexLetter: String
    let cities: [CitySuggestion]
    var id: String { code }
}
