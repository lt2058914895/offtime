import SwiftUI
import Combine
import SwiftData

// MARK: - CityDetailViewModel

/// 一个可联系槽位：本地触发时刻与目标城市对应时刻都使用分钟制。
struct ContactableSlot: Identifiable, Equatable {
    let localMinuteOfDay: Int
    let targetMinuteOfDay: Int
    let date: Date

    var id: Int { localMinuteOfDay }
}

struct ContactableTimeRange: Identifiable, Equatable, Hashable {
    let startMinuteOfDay: Int
    let endMinuteOfDay: Int

    var id: Int { startMinuteOfDay }
    var durationMinutes: Int {
        max(0, endMinuteOfDay - startMinuteOfDay)
    }

    var text: String {
        "\(MinuteTime.text(startMinuteOfDay))–\(MinuteTime.text(endMinuteOfDay))"
    }

    func durationText(bundle: Bundle = .main) -> String {
        let hours = durationMinutes / MinuteTime.minutesPerHour
        let minutes = durationMinutes % MinuteTime.minutesPerHour

        if hours == 0 {
            return String(
                format: bundle.localizedString(
                    forKey: "detail.contactable.duration.minutes",
                    value: nil,
                    table: nil
                ),
                minutes
            )
        }
        if minutes == 0 {
            return String(
                format: bundle.localizedString(
                    forKey: "detail.contactable.duration.hours",
                    value: nil,
                    table: nil
                ),
                hours
            )
        }
        return String(
            format: bundle.localizedString(
                forKey: "detail.contactable.duration.hoursMinutes",
                value: nil,
                table: nil
            ),
            hours,
            minutes
        )
    }
}

struct WeeklyContactableScheduleGroup: Identifiable, Equatable {
    let weekdays: [WorkweekDay]
    let ranges: [ContactableTimeRange]

    var id: Int { weekdays.first?.isoWeekday ?? 0 }
}

enum CityDetailAvailabilityState: Equatable {
    case contactableNow
    case noCommonWorkday
    case noCommonWorkingHours
    case todayRestDay(nextDate: Date?)
    case nextAvailable(Date)
    case noOverlap
    case invalidSchedule
}

@MainActor
final class CityDetailViewModel: ObservableObject {
    @Published var currentDate: Date = Date()
    @Published var localWorkStartMinutes: Int = MinuteTime.defaultWorkStartMinutes
    @Published var localWorkEndMinutes: Int = MinuteTime.defaultWorkEndMinutes
    @Published var targetWorkStartMinutes: Int
    @Published var targetWorkEndMinutes: Int
    @Published var localWorkdays: Workweek = .default
    @Published var targetWorkdays: Workweek = .default
    @Published var use24Hour: Bool = true
    @Published var localTimezoneId: String = TimeZone.autoupdatingCurrent.identifier
    /// 设置页当前城市名覆盖（优先于时区反推）
    @Published var localCityNameOverride: String?
    /// 设置页当前城市英文名覆盖（优先于时区反推）
    @Published var localCityEnOverride: String?
    @Published var reminders: [CityReminderGroup] = []
    @Published var reminderStatus: String?
    @Published private(set) var reminderStatusIsError = false
    @Published private(set) var customName: String?

    let city: CityModel
    private let timezoneService = TimezoneService.shared
    private let reminderService: CityReminderService

    init(
        city: CityModel,
        reminderService: CityReminderService? = nil
    ) {
        self.city = city
        self.customName = CityDisplay.normalizedCustomName(city.customName)
        self.reminderService = reminderService ?? CityReminderService(
            modelContainer: CityService.shared.modelContainer
        )
        let targetWorkHours = city.workHours.sanitized()
        let localWorkHours = AppSettings.storedLocalWorkHours.sanitized()
        self.targetWorkStartMinutes = targetWorkHours.startMinutes
        self.targetWorkEndMinutes = targetWorkHours.endMinutes
        self.localWorkStartMinutes = localWorkHours.startMinutes
        self.localWorkEndMinutes = localWorkHours.endMinutes
        self.targetWorkdays = city.workdays
        self.localWorkdays = AppSettings.storedLocalWorkdays
    }

    var displayName: String {
        CityDisplay.primaryName(
            cityName: city.cityName,
            cityEn: city.cityEn,
            customName: customName
        )
    }

    func updateLocalSchedule(hours: WorkHours, workdays: Workweek) {
        let sanitized = hours.sanitized()
        localWorkStartMinutes = sanitized.startMinutes
        localWorkEndMinutes = sanitized.endMinutes
        localWorkdays = workdays
    }

    // MARK: - Time Display

    var cityTime: String {
        if use24Hour {
            return timezoneService.getLocalTime24(timezoneId: city.timezoneId, date: currentDate) ?? "--:--"
        }
        return timezoneService.getLocalTime12(timezoneId: city.timezoneId, date: currentDate) ?? "--:--"
    }

    var localTime: String {
        if use24Hour {
            return timezoneService.getLocalTime24(timezoneId: localTimezoneId, date: currentDate) ?? "--:--"
        }
        return timezoneService.getLocalTime12(timezoneId: localTimezoneId, date: currentDate) ?? "--:--"
    }

    var timeDifference: String {
        timezoneService.getTimeDifferenceBetween(sourceTimezoneId: localTimezoneId, targetTimezoneId: city.timezoneId, date: currentDate).offset
    }

    /// 目标城市当前时间相对本地的跨天标签（昨日/明日）
    var targetCrossDay: String? {
        timezoneService.getTimeDifferenceBetween(sourceTimezoneId: localTimezoneId, targetTimezoneId: city.timezoneId, date: currentDate).crossDay
    }

    private var localWorkHours: WorkHours {
        WorkHours(startMinutes: localWorkStartMinutes, endMinutes: localWorkEndMinutes).sanitized()
    }

    private var targetWorkHours: WorkHours {
        WorkHours(startMinutes: targetWorkStartMinutes, endMinutes: targetWorkEndMinutes).sanitized()
    }

    /// 可联系重叠时段（时间轴以目标城市 24 小时展示，双方均在各自工作时段内）
    var overlap: WorkingHoursOverlap {
        let key = OverlapKey(
            date: currentDate,
            localTimezoneId: localTimezoneId,
            targetTimezoneId: city.timezoneId,
            localWorkHours: localWorkHours,
            targetWorkHours: targetWorkHours,
            localWorkdays: localWorkdays,
            targetWorkdays: targetWorkdays
        )
        if let cachedOverlap, cachedOverlap.key == key {
            return cachedOverlap.value
        }

        let overlap = timezoneService.getWorkingHoursOverlap(
            timezoneId: city.timezoneId,
            date: currentDate,
            localTimezoneId: localTimezoneId,
            localWorkStartMinutes: localWorkHours.startMinutes,
            localWorkEndMinutes: localWorkHours.endMinutes,
            targetWorkStartMinutes: targetWorkHours.startMinutes,
            targetWorkEndMinutes: targetWorkHours.endMinutes,
            localWorkdays: localWorkdays,
            targetWorkdays: targetWorkdays
        )
        cachedOverlap = (key, overlap)
        return overlap
    }

    private struct WeeklyScheduleAnalysis {
        let hasCommonWorkday: Bool
        let contactableSlots: [ContactableSlot]
        let rangesByWeekday: [WorkweekDay: [ContactableTimeRange]]
    }

    private struct WeeklyAnalysisKey: Equatable {
        let date: Date
        let localTimezoneId: String
        let targetTimezoneId: String
        let localWorkHours: WorkHours
        let targetWorkHours: WorkHours
        let localWorkdays: Workweek
        let targetWorkdays: Workweek
    }

    private struct OverlapKey: Equatable {
        let date: Date
        let localTimezoneId: String
        let targetTimezoneId: String
        let localWorkHours: WorkHours
        let targetWorkHours: WorkHours
        let localWorkdays: Workweek
        let targetWorkdays: Workweek
    }

    private var cachedWeeklyAnalysis: (key: WeeklyAnalysisKey, value: WeeklyScheduleAnalysis?)?
    private var cachedOverlap: (key: OverlapKey, value: WorkingHoursOverlap)?

    /// 扫描未来 8 个本地自然日，区分“没有共同工作日”和“有共同工作日但没有时间交集”。
    /// 工作日与每日时间都使用同一绝对时刻在双方时区下的当地日期判断。
    private func analyzeNextWeek() -> WeeklyScheduleAnalysis? {
        guard let localTimezone = TimeZone(identifier: localTimezoneId) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = localTimezone
        guard let localDay = calendar.dateInterval(of: .day, for: currentDate)?.start else {
            return nil
        }
        let key = WeeklyAnalysisKey(
            date: localDay,
            localTimezoneId: localTimezoneId,
            targetTimezoneId: city.timezoneId,
            localWorkHours: localWorkHours,
            targetWorkHours: targetWorkHours,
            localWorkdays: localWorkdays,
            targetWorkdays: targetWorkdays
        )
        if let cachedWeeklyAnalysis, cachedWeeklyAnalysis.key == key {
            return cachedWeeklyAnalysis.value
        }

        let analysis = makeWeeklyScheduleAnalysis()
        cachedWeeklyAnalysis = (key, analysis)
        return analysis
    }

    private func makeWeeklyScheduleAnalysis() -> WeeklyScheduleAnalysis? {
        guard let targetTZ = TimeZone(identifier: city.timezoneId),
              let localTZ = TimeZone(identifier: localTimezoneId) else {
            return nil
        }

        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = localTZ
        var targetCalendar = Calendar(identifier: .gregorian)
        targetCalendar.timeZone = targetTZ
        guard let localToday = localCalendar.dateInterval(of: .day, for: currentDate)?.start else {
            return nil
        }

        let resolvedLocalHours = localWorkHours
        let resolvedTargetHours = targetWorkHours
        var hasCommonWorkday = false
        var slotsByMinute: [Int: ContactableSlot] = [:]
        var minutesByWeekday: [WorkweekDay: Set<Int>] = [:]

        for dayOffset in 0..<8 {
            guard let localDay = localCalendar.date(
                byAdding: .day,
                value: dayOffset,
                to: localToday
            ) else {
                continue
            }
            let localWeekday = WorkweekDay(
                calendarWeekday: localCalendar.component(.weekday, from: localDay)
            )

            for localMinute in stride(
                from: 0,
                to: MinuteTime.minutesPerDay,
                by: MinuteTime.stepMinutes
            ) {
                guard let date = MinuteTime.date(
                    on: localDay,
                    minuteOfDay: localMinute,
                    calendar: localCalendar
                ) else {
                    continue
                }

                let bothOnWorkday = localWorkdays.contains(date: date, timeZone: localTZ)
                    && targetWorkdays.contains(date: date, timeZone: targetTZ)
                guard bothOnWorkday else { continue }
                hasCommonWorkday = true

                let targetMinute = targetCalendar.component(.hour, from: date)
                    * MinuteTime.minutesPerHour
                    + targetCalendar.component(.minute, from: date)
                guard resolvedLocalHours.contains(localMinute),
                      resolvedTargetHours.contains(targetMinute) else {
                    continue
                }

                if let localWeekday {
                    minutesByWeekday[localWeekday, default: []].insert(localMinute)
                }
                if slotsByMinute[localMinute] == nil {
                    slotsByMinute[localMinute] = ContactableSlot(
                        localMinuteOfDay: localMinute,
                        targetMinuteOfDay: targetMinute,
                        date: date
                    )
                }
            }
        }

        let rangesByWeekday = Dictionary(
            uniqueKeysWithValues: WorkweekDay.allCases.map { weekday in
                (
                    weekday,
                    contactableTimeRanges(from: minutesByWeekday[weekday] ?? [])
                )
            }
        )
        return WeeklyScheduleAnalysis(
            hasCommonWorkday: hasCommonWorkday,
            contactableSlots: slotsByMinute.values.sorted {
                $0.localMinuteOfDay < $1.localMinuteOfDay
            },
            rangesByWeekday: rangesByWeekday
        )
    }

    /// 提醒模板：只包含在至少一个共同工作日实际出现过的本地时间槽。
    var weeklyContactableSlots: [ContactableSlot] {
        analyzeNextWeek()?.contactableSlots ?? []
    }

    /// 固定每周日程：按周一至周日展示每日可联系区间，并合并连续且相同的日期。
    var weeklyContactableScheduleGroups: [WeeklyContactableScheduleGroup] {
        guard let rangesByWeekday = analyzeNextWeek()?.rangesByWeekday else {
            return []
        }

        var groups: [WeeklyContactableScheduleGroup] = []
        for weekday in WorkweekDay.allCases {
            let ranges = rangesByWeekday[weekday] ?? []
            if let last = groups.last, last.ranges == ranges {
                groups[groups.count - 1] = WeeklyContactableScheduleGroup(
                    weekdays: last.weekdays + [weekday],
                    ranges: ranges
                )
            } else {
                groups.append(
                    WeeklyContactableScheduleGroup(
                        weekdays: [weekday],
                        ranges: ranges
                    )
                )
            }
        }
        return groups.filter { !$0.ranges.isEmpty }
    }

    func weekdayLabel(for group: WeeklyContactableScheduleGroup) -> String {
        if group.weekdays.count == WorkweekDay.allCases.count {
            return String(localized: "detail.contactable.everyDay")
        }
        if group.weekdays.count >= 3,
           let first = group.weekdays.first,
           let last = group.weekdays.last {
            return String(
                format: String(localized: "detail.contactable.dayRange"),
                first.shortLocalizedName,
                last.shortLocalizedName
            )
        }
        return group.weekdays
            .map(\.shortLocalizedName)
            .joined(separator: String(localized: "detail.workdays.separator"))
    }

    private func contactableTimeRanges(from minutes: Set<Int>) -> [ContactableTimeRange] {
        let slots = minutes.map { $0 / MinuteTime.stepMinutes }.sorted()
        guard let firstSlot = slots.first else { return [] }

        var ranges: [ContactableTimeRange] = []
        var startSlot = firstSlot
        var previousSlot = firstSlot
        for slot in slots.dropFirst() {
            if slot == previousSlot + 1 {
                previousSlot = slot
                continue
            }
            ranges.append(
                ContactableTimeRange(
                    startMinuteOfDay: startSlot * MinuteTime.stepMinutes,
                    endMinuteOfDay: (previousSlot + 1) * MinuteTime.stepMinutes
                )
            )
            startSlot = slot
            previousSlot = slot
        }
        ranges.append(
            ContactableTimeRange(
                startMinuteOfDay: startSlot * MinuteTime.stepMinutes,
                endMinuteOfDay: (previousSlot + 1) * MinuteTime.stepMinutes
            )
        )
        return ranges
    }

    var availabilityState: CityDetailAvailabilityState {
        let overlap = overlap
        if overlap.isCurrentlyOverlapping {
            return .contactableNow
        }
        guard let analysis = analyzeNextWeek() else {
            return .invalidSchedule
        }
        guard analysis.hasCommonWorkday else {
            return .noCommonWorkday
        }
        guard !analysis.contactableSlots.isEmpty else {
            return .noCommonWorkingHours
        }
        if isLocalRestDay || isTargetRestDay {
            return .todayRestDay(nextDate: overlap.nextOverlapDate)
        }
        if let nextOverlapDate = overlap.nextOverlapDate {
            return .nextAvailable(nextOverlapDate)
        }
        return .noOverlap
    }

    var isReminderCreationUnavailable: Bool {
        switch availabilityState {
        case .noCommonWorkday, .noCommonWorkingHours, .invalidSchedule:
            return true
        case .contactableNow, .todayRestDay, .nextAvailable, .noOverlap:
            return false
        }
    }

    /// 与时钟列表一致的可联系状态提示
    var overlapStatusText: String {
        switch availabilityState {
        case .contactableNow:
            return String(localized: "detail.contactable.now")
        case .noCommonWorkday:
            return String(localized: "detail.contactable.noCommonWorkday")
        case .noCommonWorkingHours:
            return String(localized: "detail.contactable.noCommonWorkingHours")
        case .todayRestDay:
            return restDayStatusText ?? String(localized: "detail.workdays.restDay")
        case .nextAvailable(let nextOverlapDate):
            return String(
                format: String(localized: "detail.contactable.next"),
                nextOverlapText(nextOverlapDate)
            )
        case .noOverlap, .invalidSchedule:
            return String(localized: "detail.contactable.noNext")
        }
    }

    var isLocalRestDay: Bool {
        guard let timezone = TimeZone(identifier: localTimezoneId) else { return false }
        return localWorkdays.isRestDay(date: currentDate, timeZone: timezone)
    }

    var isTargetRestDay: Bool {
        guard let timezone = TimeZone(identifier: city.timezoneId) else { return false }
        return targetWorkdays.isRestDay(date: currentDate, timeZone: timezone)
    }

    var restDayStatusText: String? {
        guard isLocalRestDay || isTargetRestDay else { return nil }
        guard let nextOverlapDate = overlap.nextOverlapDate else {
            return String(localized: "detail.workdays.restDay")
        }
        return String(
            format: String(localized: "detail.contactable.restDay"),
            nextOverlapText(nextOverlapDate)
        )
    }

    private func nextOverlapText(_ date: Date) -> String {
        guard let localTimezone = TimeZone(identifier: localTimezoneId) else {
            return ""
        }
        return DateDisplayFormat.relativeDateTime(
            date,
            relativeTo: currentDate,
            timezone: localTimezone,
            use24Hour: use24Hour
        )
    }

    /// 每日时间模板（按本地 30 分钟时间轴排列），只检查每天工作时间。
    /// 该模板继续用于休息日兼容和已有提醒校验；新提醒改用每周可提醒模板。
    var contactableSlots: [ContactableSlot] {
        guard let targetTZ = TimeZone(identifier: city.timezoneId),
              let localTZ = TimeZone(identifier: localTimezoneId) else {
            return []
        }

        var targetCal = Calendar(identifier: .gregorian)
        targetCal.timeZone = targetTZ
        var localCal = Calendar(identifier: .gregorian)
        localCal.timeZone = localTZ
        guard let localDayStart = localCal.dateInterval(of: .day, for: currentDate)?.start else {
            return []
        }

        let resolvedLocalHours = localWorkHours
        let resolvedTargetHours = targetWorkHours
        var slots: [ContactableSlot] = []
        slots.reserveCapacity(MinuteTime.slotCount)

        for minuteOfDay in stride(from: 0, to: MinuteTime.minutesPerDay, by: MinuteTime.stepMinutes) {
            guard let date = MinuteTime.date(
                on: localDayStart,
                minuteOfDay: minuteOfDay,
                calendar: localCal
            ) else { continue }
            let targetMinute = targetCal.component(.hour, from: date) * MinuteTime.minutesPerHour
                + targetCal.component(.minute, from: date)
            guard resolvedLocalHours.contains(minuteOfDay),
                  resolvedTargetHours.contains(targetMinute) else {
                continue
            }

            slots.append(
                ContactableSlot(
                    localMinuteOfDay: minuteOfDay,
                    targetMinuteOfDay: targetMinute,
                    date: date
                )
            )
        }
        return slots
    }

    /// 可联系槽位的本地分钟列表，用于判断提醒是否已超出工作时段。
    var contactableLocalMinutes: [Int] {
        contactableSlots.map(\.localMinuteOfDay)
    }

    /// 兼容旧调用：按目标城市整点返回可联系小时（仅用于非 UI 的旧逻辑）。
    var contactableTargetHours: [Int] {
        contactableSlots
            .map { $0.targetMinuteOfDay / MinuteTime.minutesPerHour }
            .reduce(into: [Int]()) { result, hour in
                if result.last != hour { result.append(hour) }
            }
    }

    /// 目标城市时刻与同一绝对时刻在本地时区所属日期的跨天关系；同一天不标记
    func targetDayLabel(for date: Date) -> String? {
        guard let targetTZ = TimeZone(identifier: city.timezoneId),
              let localTZ = TimeZone(identifier: localTimezoneId) else {
            return nil
        }

        var targetCal = Calendar(identifier: .gregorian)
        targetCal.timeZone = targetTZ
        var localCal = Calendar(identifier: .gregorian)
        localCal.timeZone = localTZ

        let dateComponents: Set<Calendar.Component> = [.year, .month, .day]
        let targetComponents = targetCal.dateComponents(dateComponents, from: date)
        let localComponents = localCal.dateComponents(dateComponents, from: date)

        guard let targetYear = targetComponents.year,
              let targetMonth = targetComponents.month,
              let targetDay = targetComponents.day,
              let localYear = localComponents.year,
              let localMonth = localComponents.month,
              let localDay = localComponents.day else {
            return nil
        }

        if targetYear < localYear
            || (targetYear == localYear && targetMonth < localMonth)
            || (targetYear == localYear && targetMonth == localMonth && targetDay < localDay) {
            return String(localized: "clock.yesterday")
        }

        if targetYear > localYear
            || (targetYear == localYear && targetMonth > localMonth)
            || (targetYear == localYear && targetMonth == localMonth && targetDay > localDay) {
            return String(localized: "clock.tomorrow")
        }

        return nil
    }

    /// 保存目标城市工作时段与工作周。返回目标城市工作周是否变化。
    @discardableResult
    func saveWorkHours(using coordinator: CityDataCoordinator) async -> Bool {
        let resolvedTargetHours = targetWorkHours
        targetWorkStartMinutes = resolvedTargetHours.startMinutes
        targetWorkEndMinutes = resolvedTargetHours.endMinutes
        do {
            let changed = try await coordinator.updateWorkHoursAndWorkdays(
                id: city.id,
                workHours: resolvedTargetHours,
                workdays: targetWorkdays
            )
            city.updateWorkHours(resolvedTargetHours)
            city.updateWorkdays(targetWorkdays)
            return changed
        } catch {
            reminderStatus = String(localized: "detail.workdays.invalid")
            reminderStatusIsError = true
            return false
        }
    }

    /// 保存单条城市记录的称呼；空值表示恢复真实城市名展示。
    @discardableResult
    func updateCustomName(
        _ value: String?,
        using coordinator: CityDataCoordinator
    ) async -> Bool {
        let normalizedName = CityDisplay.normalizedCustomName(value)
        guard normalizedName != customName else { return true }
        let notificationTitle = CityDisplay.primaryName(
            cityName: city.cityName,
            cityEn: city.cityEn,
            customName: normalizedName
        )

        do {
            try await coordinator.updateCustomName(id: city.id, customName: normalizedName)
            customName = normalizedName
            city.customName = normalizedName

            let report = await reminderService.rescheduleReminders(
                for: city.id,
                notificationTitle: notificationTitle
            )
            if let failure = report.failures.first {
                reminderStatus = failure
                reminderStatusIsError = true
            } else {
                reminderStatus = nil
                reminderStatusIsError = false
            }
            return true
        } catch {
            reminderStatus = error.localizedDescription
            reminderStatusIsError = true
            return false
        }
    }

    func rescheduleRemindersAfterTargetWorkdayChange() async -> ReminderSchedulingReport {
        await reminderService.rescheduleRemindersForWorkdayChanges(targetCityID: city.id)
    }

    // MARK: - City Reminder

    /// 已超出当前工作时段的提醒（本地触发分钟不在可联系槽位中）
    var orphanedReminders: [CityReminderGroup] {
        let contactableSet = Set(contactableLocalMinutes)
        return reminders.filter {
            !contactableSet.contains($0.hour * MinuteTime.minutesPerHour + $0.minute)
        }
    }

    func loadReminders() async {
        do {
            reminders = try await reminderService.reminders(for: city.id)
        } catch {
            reminders = []
            reminderStatus = error.localizedDescription
            reminderStatusIsError = true
        }
    }

    /// 为可联系时段添加提醒：固定使用添加时的当前城市时间。
    @discardableResult
    func addContactableReminder(
        localMinuteOfDay: Int,
        targetMinuteOfDay: Int,
        weekdayPolicy: CityReminderWeekdayPolicy
    ) async -> Bool {
        reminderStatus = nil
        switch availabilityState {
        case .noCommonWorkday:
            reminderStatus = CityReminderError.noCommonWorkday.localizedDescription
            reminderStatusIsError = true
            return false
        case .noCommonWorkingHours:
            reminderStatus = String(localized: "city.reminder.error.no-common-hours")
            reminderStatusIsError = true
            return false
        case .invalidSchedule:
            reminderStatus = CityReminderError.invalidTimezone.localizedDescription
            reminderStatusIsError = true
            return false
        case .contactableNow, .todayRestDay, .nextAvailable, .noOverlap:
            break
        }
        guard weeklyContactableSlots.contains(where: {
            $0.localMinuteOfDay == localMinuteOfDay
                && $0.targetMinuteOfDay == targetMinuteOfDay
        }) else {
            reminderStatus = String(localized: "city.reminder.error.no-common-hours")
            reminderStatusIsError = true
            return false
        }
        guard !hasReminder(atLocalMinute: localMinuteOfDay) else {
            reminderStatus = String(localized: "city.reminder.duplicate")
            reminderStatusIsError = true
            return false
        }

        guard MinuteTime.isValidClockTime(
            hour: MinuteTime.hour(of: localMinuteOfDay),
            minute: MinuteTime.minute(of: localMinuteOfDay)
        ) else {
            reminderStatus = CityReminderError.invalidTime.localizedDescription
            reminderStatusIsError = true
            return false
        }

        do {
            try await reminderService.addReminder(
                cityID: city.id,
                cityName: city.cityName,
                timezoneId: localTimezoneId,
                hour: MinuteTime.hour(of: localMinuteOfDay),
                minute: MinuteTime.minute(of: localMinuteOfDay),
                weekdayPolicy: weekdayPolicy,
                targetTimezoneId: city.timezoneId,
                targetHour: MinuteTime.hour(of: targetMinuteOfDay),
                targetMinute: MinuteTime.minute(of: targetMinuteOfDay),
                triggerCityName: localCityName,
                triggerCityEn: localCityEn
            )
            await loadReminders()
            reminderStatus = nil
            reminderStatusIsError = false
            return true
        } catch {
            reminderStatus = error.localizedDescription
            reminderStatusIsError = true
            return false
        }
    }

    /// 兼容旧调用：按整点添加提醒。
    @discardableResult
    func addContactableReminder(
        localHour: Int,
        targetHour: Int,
        weekdayPolicy: CityReminderWeekdayPolicy
    ) async -> Bool {
        await addContactableReminder(
            localMinuteOfDay: localHour * MinuteTime.minutesPerHour,
            targetMinuteOfDay: targetHour * MinuteTime.minutesPerHour,
            weekdayPolicy: weekdayPolicy
        )
    }

    /// 指定时刻（当前城市时区）是否已有提醒
    func hasReminder(atHour hour: Int, minute: Int) -> Bool {
        reminder(atHour: hour, minute: minute) != nil
    }

    /// 指定时刻（当前城市时区）已有的提醒
    func reminder(atHour hour: Int, minute: Int) -> CityReminderGroup? {
        reminders.first {
            $0.hour == hour && $0.minute == minute
        }
    }

    func hasReminder(atLocalMinute minuteOfDay: Int) -> Bool {
        reminder(atLocalMinute: minuteOfDay) != nil
    }

    func reminder(atLocalMinute minuteOfDay: Int) -> CityReminderGroup? {
        reminder(
            atHour: MinuteTime.hour(of: minuteOfDay),
            minute: MinuteTime.minute(of: minuteOfDay)
        )
    }

    /// 当前城市名（触发提醒的城市）——优先使用设置页选择的城市名
    var localCityName: String {
        localCityNameOverride
            ?? CurrentLocation.systemTimezoneName(for: localTimezoneId)
    }

    /// 当前城市英文名——优先使用设置页选择的城市英文名
    var localCityEn: String {
        localCityEnOverride
            ?? CurrentLocation.systemTimezoneName(for: localTimezoneId)
    }

    /// 当前城市国家码
    var localCountryCode: String {
        guard localCityNameOverride != nil || localCityEnOverride != nil else {
            return ""
        }
        return CityService.countryCode(cityEn: localCityEn, timezoneId: localTimezoneId)
    }

    /// 目标城市国家码：优先取模型字段，旧数据为空时从内置城市目录按 英文名+时区 补全
    var targetCountryCode: String {
        if !city.country.isEmpty { return city.country }
        return CityService.countryCode(cityEn: city.cityEn, timezoneId: city.timezoneId)
    }

    /// 目标城市夏令时/冬令时状态
    var targetDSTStatus: String? {
        timezoneService.getDSTStatus(timezoneId: city.timezoneId, date: currentDate)
    }

    /// 目标城市某钟点对应的当前城市钟点（用于展示触发时间）
    func localHour(forTargetHour targetHour: Int) -> Int {
        guard let targetTZ = TimeZone(identifier: city.timezoneId),
              let localTZ = TimeZone(identifier: localTimezoneId) else {
            return targetHour
        }
        var targetCal = Calendar(identifier: .gregorian)
        targetCal.timeZone = targetTZ
        var localCal = Calendar(identifier: .gregorian)
        localCal.timeZone = localTZ
        let dayStart = targetCal.startOfDay(for: currentDate)
        let date = targetCal.date(byAdding: .hour, value: targetHour, to: dayStart) ?? dayStart
        return localCal.component(.hour, from: date)
    }

    func removeReminder(_ reminder: CityReminderGroup) async {
        do {
            try await reminderService.removeReminder(id: reminder.id)
            await loadReminders()
            reminderStatus = nil
            reminderStatusIsError = false
        } catch {
            reminderStatus = error.localizedDescription
            reminderStatusIsError = true
        }
    }

    func updateReminderPolicy(
        _ reminder: CityReminderGroup,
        to policy: CityReminderWeekdayPolicy
    ) async {
        do {
            try await reminderService.updateReminderPolicy(
                id: reminder.id,
                weekdayPolicy: policy
            )
            await loadReminders()
            reminderStatus = nil
            reminderStatusIsError = false
        } catch {
            reminderStatus = error.localizedDescription
            reminderStatusIsError = true
        }
    }

}
