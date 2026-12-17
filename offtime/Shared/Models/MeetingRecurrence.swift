import Foundation

nonisolated enum MeetingRecurrenceFrequency: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case weekly
    case biweekly

    var id: String { rawValue }

    var weekInterval: Int? {
        switch self {
        case .none:
            return nil
        case .weekly:
            return 1
        case .biweekly:
            return 2
        }
    }

    var localizedTitle: String {
        switch self {
        case .none:
            return String(localized: "meeting.recurrence.none")
        case .weekly:
            return String(localized: "meeting.recurrence.weekly")
        case .biweekly:
            return String(localized: "meeting.recurrence.biweekly")
        }
    }

    var localizedShortTitle: String {
        switch self {
        case .none:
            return ""
        case .weekly:
            return String(localized: "meeting.recurrence.weekly.short")
        case .biweekly:
            return String(localized: "meeting.recurrence.biweekly.short")
        }
    }
}

nonisolated struct MeetingRecurrence: Hashable, Sendable {
    let frequency: MeetingRecurrenceFrequency
    /// 重复规则以该时区的当地时间固定，不随夏令时漂移。
    let anchorTimezoneId: String
    let endDate: Date?

    init(
        frequency: MeetingRecurrenceFrequency,
        anchorTimezoneId: String,
        endDate: Date? = nil
    ) {
        self.frequency = frequency
        self.anchorTimezoneId = anchorTimezoneId
        self.endDate = endDate
    }
}

/// 周期性会议发生时间计算。以参考时区的本地日历加周，保证夏令时变化后仍保持同一当地时间。
nonisolated enum MeetingRecurrenceCalculator {
    static func occurrenceStarts(
        startDate: Date,
        durationMinutes: Int,
        recurrence: MeetingRecurrence?,
        after now: Date,
        before upperBound: Date? = nil,
        limit: Int
    ) -> [Date] {
        guard limit > 0 else { return [] }
        let duration = TimeInterval(max(durationMinutes, 0) * 60)

        guard let recurrence,
              let weekInterval = recurrence.frequency.weekInterval else {
            let isAfterEnd = recurrence?.endDate.map { startDate > $0 } ?? false
            guard !isAfterEnd,
                  upperBound.map({ startDate <= $0 }) ?? true,
                  startDate.addingTimeInterval(duration) > now else {
                return []
            }
            return [startDate]
        }

        if let endDate = recurrence.endDate,
           endDate.addingTimeInterval(duration) <= now {
            return []
        }
        if let upperBound, startDate > upperBound {
            return []
        }

        let calendar = anchorCalendar(recurrence.anchorTimezoneId)
        let stepSeconds = Double(weekInterval * 7 * 24 * 60 * 60)
        let approximateIndex = Int(floor(now.timeIntervalSince(startDate) / stepSeconds))
        var index = max(0, approximateIndex - 2)
        var results: [Date] = []
        var scanned = 0

        while results.count < limit, scanned < 1_000 {
            guard let occurrence = calendar.date(
                byAdding: .weekOfYear,
                value: index * weekInterval,
                to: startDate
            ) else {
                break
            }
            if let endDate = recurrence.endDate, occurrence > endDate {
                break
            }
            if let upperBound, occurrence > upperBound {
                break
            }
            if occurrence.addingTimeInterval(duration) > now {
                results.append(occurrence)
            }
            index += 1
            scanned += 1
        }

        return results
    }

    static func nextOccurrence(
        startDate: Date,
        durationMinutes: Int,
        recurrence: MeetingRecurrence?,
        after now: Date
    ) -> Date? {
        occurrenceStarts(
            startDate: startDate,
            durationMinutes: durationMinutes,
            recurrence: recurrence,
            after: now,
            limit: 1
        ).first
    }

    /// 返回已经结束的最后一次发生时间；无限重复或仍有未来场次时返回 nil。
    static func lastFinishedOccurrence(
        startDate: Date,
        durationMinutes: Int,
        recurrence: MeetingRecurrence?,
        before now: Date
    ) -> Date? {
        let duration = TimeInterval(max(durationMinutes, 0) * 60)
        guard let recurrence,
              let weekInterval = recurrence.frequency.weekInterval else {
            return startDate.addingTimeInterval(duration) <= now ? startDate : nil
        }
        guard let endDate = recurrence.endDate else {
            return nil
        }

        let calendar = anchorCalendar(recurrence.anchorTimezoneId)
        let stepSeconds = Double(weekInterval * 7 * 24 * 60 * 60)
        let approximateIndex = Int(ceil(endDate.timeIntervalSince(startDate) / stepSeconds)) + 1
        var index = max(0, approximateIndex)
        var scanned = 0

        while index >= 0, scanned < 1_000 {
            if let occurrence = calendar.date(
                byAdding: .weekOfYear,
                value: index * weekInterval,
                to: startDate
            ), occurrence <= endDate,
               occurrence.addingTimeInterval(duration) <= now {
                return occurrence
            }
            index -= 1
            scanned += 1
        }
        return nil
    }

    static func endOfDay(_ date: Date, timezoneId: String) -> Date {
        let calendar = anchorCalendar(timezoneId)
        let startOfDay = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: startOfDay)?
            .addingTimeInterval(-1) ?? date
    }

    private static func anchorCalendar(_ timezoneId: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timezoneId) ?? .current
        return calendar
    }
}
