import Foundation

// MARK: - Working Hours Overlap

extension TimezoneService {
    /// 工作时段默认起止分钟（9:00–18:00）。
    static let workStartMinutes = MinuteTime.defaultWorkStartMinutes
    static let workEndMinutes = MinuteTime.defaultWorkEndMinutes

    /// 兼容旧调用：参数仍按整点传入，内部换算成分钟。
    func getWorkingHoursOverlap(
        timezoneId: String,
        date: Date = Date(),
        localTimezoneId: String = TimeZone.autoupdatingCurrent.identifier,
        localWorkStart: Int = 9,
        localWorkEnd: Int = 18,
        targetWorkStart: Int = 9,
        targetWorkEnd: Int = 18
    ) -> WorkingHoursOverlap {
        getWorkingHoursOverlap(
            timezoneId: timezoneId,
            date: date,
            localTimezoneId: localTimezoneId,
            localWorkStartMinutes: localWorkStart * MinuteTime.minutesPerHour,
            localWorkEndMinutes: localWorkEnd * MinuteTime.minutesPerHour,
            targetWorkStartMinutes: targetWorkStart * MinuteTime.minutesPerHour,
            targetWorkEndMinutes: targetWorkEnd * MinuteTime.minutesPerHour
        )
    }

    /// 计算本地时区与目标时区的工作时段重叠情况（以目标城市 24 小时为轴）。
    /// 时段本身以分钟存储，按 30 分钟槽位输出；这样 9:30 开始/17:30 结束也能准确展示。
    func getWorkingHoursOverlap(
        timezoneId: String,
        date: Date = Date(),
        localTimezoneId: String = TimeZone.autoupdatingCurrent.identifier,
        localWorkStartMinutes: Int = MinuteTime.defaultWorkStartMinutes,
        localWorkEndMinutes: Int = MinuteTime.defaultWorkEndMinutes,
        targetWorkStartMinutes: Int = MinuteTime.defaultWorkStartMinutes,
        targetWorkEndMinutes: Int = MinuteTime.defaultWorkEndMinutes,
        localWorkdays: Workweek = .default,
        targetWorkdays: Workweek = .default
    ) -> WorkingHoursOverlap {
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = TimeZone(identifier: localTimezoneId) ?? .current

        guard let targetTimezone = TimeZone(identifier: timezoneId) else {
            let currentHour = localCalendar.component(.hour, from: date)
            let currentMinute = localCalendar.component(.minute, from: date)
            return WorkingHoursOverlap(
                halfHourlyOverlap: Array(repeating: false, count: MinuteTime.slotCount),
                isCurrentlyOverlapping: false,
                nextOverlapDate: nil,
                currentAxisHour: Double(currentHour) + Double(currentMinute) / 60.0
            )
        }

        var targetCalendar = Calendar(identifier: .gregorian)
        targetCalendar.timeZone = targetTimezone

        let currentTargetHour = targetCalendar.component(.hour, from: date)
        let currentTargetMinute = targetCalendar.component(.minute, from: date)
        let currentAxisHour = Double(currentTargetHour) + Double(currentTargetMinute) / 60.0

        let empty = WorkingHoursOverlap(
            halfHourlyOverlap: Array(repeating: false, count: MinuteTime.slotCount),
            isCurrentlyOverlapping: false,
            nextOverlapDate: nil,
            currentAxisHour: currentAxisHour
        )

        guard let targetStartOfDay = targetCalendar.dateInterval(of: .day, for: date)?.start else {
            return empty
        }

        let localWorkHours = WorkHours(
            startMinutes: localWorkStartMinutes,
            endMinutes: localWorkEndMinutes
        ).sanitized()
        let targetWorkHours = WorkHours(
            startMinutes: targetWorkStartMinutes,
            endMinutes: targetWorkEndMinutes
        ).sanitized()

        func minuteOfDay(for date: Date, calendar: Calendar) -> Int {
            calendar.component(.hour, from: date) * MinuteTime.minutesPerHour
                + calendar.component(.minute, from: date)
        }

        func isOverlapping(at date: Date) -> Bool {
            let localMinute = minuteOfDay(for: date, calendar: localCalendar)
            let targetMinute = minuteOfDay(for: date, calendar: targetCalendar)
            return localWorkdays.contains(date: date, timeZone: localCalendar.timeZone)
                && targetWorkdays.contains(date: date, timeZone: targetCalendar.timeZone)
                && localWorkHours.contains(localMinute)
                && targetWorkHours.contains(targetMinute)
        }

        var halfHourlyOverlap: [Bool] = []
        halfHourlyOverlap.reserveCapacity(MinuteTime.slotCount)
        for slot in 0..<MinuteTime.slotCount {
            let minuteOfDay = slot * MinuteTime.stepMinutes
            guard let slotDate = MinuteTime.date(
                on: targetStartOfDay,
                minuteOfDay: minuteOfDay,
                calendar: targetCalendar
            ) else {
                halfHourlyOverlap.append(false)
                continue
            }
            halfHourlyOverlap.append(isOverlapping(at: slotDate))
        }

        let isCurrentlyOverlapping = isOverlapping(at: date)
        var nextOverlapDate: Date?

        // 当前不在重叠中时，沿真实的半小时边界向后找。
        // 使用 Calendar.nextDate 而不是按墙上时间重建 48 个槽位，
        // 这样秋令时重复的 01:00 / 01:30 两次出现都能参与搜索。
        if !isCurrentlyOverlapping,
           let endDate = targetCalendar.date(byAdding: .day, value: 8, to: targetStartOfDay) {
            func nextHalfHourBoundary(after date: Date) -> Date? {
                let onTheHour = targetCalendar.nextDate(
                    after: date,
                    matching: DateComponents(minute: 0, second: 0),
                    matchingPolicy: .nextTime,
                    repeatedTimePolicy: .first,
                    direction: .forward
                )
                let onTheHalfHour = targetCalendar.nextDate(
                    after: date,
                    matching: DateComponents(minute: 30, second: 0),
                    matchingPolicy: .nextTime,
                    repeatedTimePolicy: .first,
                    direction: .forward
                )
                return [onTheHour, onTheHalfHour].compactMap { $0 }.min()
            }

            var candidate = nextHalfHourBoundary(after: date)
            while let slotDate = candidate, slotDate < endDate {
                if isOverlapping(at: slotDate) {
                    nextOverlapDate = slotDate
                    break
                }
                candidate = nextHalfHourBoundary(after: slotDate)
            }
        }

        return WorkingHoursOverlap(
            halfHourlyOverlap: halfHourlyOverlap,
            isCurrentlyOverlapping: isCurrentlyOverlapping,
            nextOverlapDate: nextOverlapDate,
            currentAxisHour: currentAxisHour
        )
    }
}
