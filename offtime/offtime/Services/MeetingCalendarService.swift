import EventKit
import Foundation

enum MeetingCalendarServiceError: LocalizedError, Equatable {
    case accessDenied
    case noDefaultCalendar
    case invalidTimeRange

    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return AppDisplay.text("meeting.calendar.error.access", AppDisplay.name)
        case .noDefaultCalendar:
            return String(localized: "meeting.calendar.error.noCalendar")
        case .invalidTimeRange:
            return String(localized: "meeting.calendar.error.invalidTime")
        }
    }

    var requiresSettingsAction: Bool {
        self == .accessDenied
    }
}

enum MeetingCalendarAccessStatus: Equatable {
    case notDetermined
    case fullAccess
    case writeOnly
    case denied
    case restricted

    var canReadEvents: Bool {
        self == .fullAccess
    }
}

struct MeetingCalendarEditorContext: Identifiable {
    let id = UUID()
    let eventStore: EKEventStore
    let event: EKEvent
}

actor MeetingCalendarBusyIntervalCache {
    typealias Query = @Sendable (Date, Date) -> [MeetingBusyInterval]

    private struct Snapshot {
        let startDate: Date
        let endDate: Date
        let intervals: [MeetingBusyInterval]
        var lastAccess: UInt64
    }

    private static let maximumSnapshotCount = 6

    private let store: EKEventStore?
    private let queryOverride: Query?
    private var snapshots: [Snapshot] = []
    private var accessCounter: UInt64 = 0

    init() {
        store = EKEventStore()
        queryOverride = nil
    }

    init(query: @escaping Query) {
        store = nil
        queryOverride = query
    }

    /// 使用已有快照裁剪结果；没有完整覆盖范围时才查询 EventKit。
    func intervals(
        from startDate: Date,
        to endDate: Date,
        refreshing: Bool = false
    ) -> [MeetingBusyInterval] {
        guard startDate < endDate else { return [] }

        if refreshing {
            snapshots.removeAll(keepingCapacity: true)
        } else if let index = coveringSnapshotIndex(
            from: startDate,
            to: endDate
        ) {
            accessCounter &+= 1
            snapshots[index].lastAccess = accessCounter
            return Self.clipped(
                snapshots[index].intervals,
                from: startDate,
                to: endDate
            )
        }

        let intervals = Self.clipped(
            query(from: startDate, to: endDate),
            from: startDate,
            to: endDate
        )
        insert(
            Snapshot(
                startDate: startDate,
                endDate: endDate,
                intervals: intervals,
                lastAccess: nextAccessValue()
            )
        )
        return intervals
    }

    func invalidate() {
        snapshots.removeAll(keepingCapacity: true)
    }

    private func query(from startDate: Date, to endDate: Date) -> [MeetingBusyInterval] {
        if let queryOverride {
            return queryOverride(startDate, endDate)
        }
        guard let store else { return [] }

        let predicate = store.predicateForEvents(
            withStart: startDate,
            end: endDate,
            calendars: nil
        )
        return store.events(matching: predicate).compactMap { event in
            guard !event.isAllDay,
                  event.availability != .free,
                  event.status != .canceled,
                  let eventStart = event.startDate,
                  let eventEnd = event.endDate,
                  eventEnd > eventStart else {
                return nil
            }
            let baseIdentifier = event.eventIdentifier
                ?? event.calendarItemIdentifier
            return MeetingBusyInterval(
                id: "\(baseIdentifier)-\(Int(eventStart.timeIntervalSince1970))",
                startDate: eventStart,
                endDate: eventEnd
            )
        }
    }

    private func coveringSnapshotIndex(
        from startDate: Date,
        to endDate: Date
    ) -> Int? {
        snapshots.firstIndex {
            $0.startDate <= startDate && $0.endDate >= endDate
        }
    }

    private func insert(_ snapshot: Snapshot) {
        snapshots.removeAll {
            $0.startDate >= snapshot.startDate && $0.endDate <= snapshot.endDate
        }
        snapshots.append(snapshot)

        while snapshots.count > Self.maximumSnapshotCount,
              let oldestIndex = snapshots.indices.min(by: {
                  snapshots[$0].lastAccess < snapshots[$1].lastAccess
              }) {
            snapshots.remove(at: oldestIndex)
        }
    }

    private func nextAccessValue() -> UInt64 {
        accessCounter &+= 1
        return accessCounter
    }

    private static func clipped(
        _ intervals: [MeetingBusyInterval],
        from startDate: Date,
        to endDate: Date
    ) -> [MeetingBusyInterval] {
        intervals.compactMap { interval in
            let clippedStart = max(interval.startDate, startDate)
            let clippedEnd = min(interval.endDate, endDate)
            guard clippedEnd > clippedStart else { return nil }
            return MeetingBusyInterval(
                id: interval.id,
                startDate: clippedStart,
                endDate: clippedEnd
            )
        }
        .sorted(by: Self.intervalSort)
    }

    private static func intervalSort(
        _ lhs: MeetingBusyInterval,
        _ rhs: MeetingBusyInterval
    ) -> Bool {
        if lhs.startDate != rhs.startDate {
            return lhs.startDate < rhs.startDate
        }
        if lhs.endDate != rhs.endDate {
            return lhs.endDate < rhs.endDate
        }
        return lhs.id < rhs.id
    }
}

@MainActor
final class MeetingCalendarService {
    static let shared = MeetingCalendarService()
    private static let legacyEventIdentifiersKey = "meeting.calendar.eventIdentifiers.v1"

    private let store = EKEventStore()
    private let busyIntervalCache = MeetingCalendarBusyIntervalCache()

    private init() {}

    static func clearLegacyTrackingData() {
        UserDefaults.standard.removeObject(forKey: legacyEventIdentifiersKey)
    }

    var accessStatus: MeetingCalendarAccessStatus {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized:
            return .fullAccess
        case .writeOnly:
            return .writeOnly
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        @unknown default:
            return .denied
        }
    }

    /// 申请读取系统日历事件所需的完整权限；尚未决定或仅有写入权限时可升级授权。
    func requestFullCalendarAccessIfNeeded() async -> Bool {
        switch accessStatus {
        case .fullAccess:
            return true
        case .notDetermined, .writeOnly:
            return await withCheckedContinuation { continuation in
                store.requestFullAccessToEvents { granted, _ in
                    continuation.resume(returning: granted)
                }
            }
        case .denied, .restricted:
            return false
        }
    }

    /// 读取指定时间范围内会占用时间的系统日历事件；完整覆盖范围直接复用快照。
    func busyIntervals(
        from startDate: Date,
        to endDate: Date
    ) async -> [MeetingBusyInterval] {
        await loadBusyIntervals(
            from: startDate,
            to: endDate,
            refreshing: false
        )
    }

    /// 强制刷新指定范围，用于系统日历写入、变更通知和回到前台后的校验。
    func refreshBusyIntervals(
        from startDate: Date,
        to endDate: Date
    ) async -> [MeetingBusyInterval] {
        await loadBusyIntervals(
            from: startDate,
            to: endDate,
            refreshing: true
        )
    }

    func invalidateBusyIntervalCache() async {
        await busyIntervalCache.invalidate()
    }

    private func loadBusyIntervals(
        from startDate: Date,
        to endDate: Date,
        refreshing: Bool
    ) async -> [MeetingBusyInterval] {
        guard startDate < endDate, accessStatus.canReadEvents else {
            await busyIntervalCache.invalidate()
            return []
        }
        return await busyIntervalCache.intervals(
            from: startDate,
            to: endDate,
            refreshing: refreshing
        )
    }

    /// 申请写入权限并准备预填事件，实际保存由系统日历编辑界面完成。
    func prepareEditor(
        event: MeetingCalendarEvent,
        title: String? = nil,
        location: String? = nil,
        notes: String? = nil,
        url: URL? = nil,
        leadTimeMinutes: Int?
    ) async throws -> MeetingCalendarEditorContext {
        let endDate = event.startDate.addingTimeInterval(
            Double(event.durationMinutes) * 60
        )
        guard event.durationMinutes > 0, event.startDate < endDate else {
            throw MeetingCalendarServiceError.invalidTimeRange
        }
        guard await requestCalendarAccess() else {
            throw MeetingCalendarServiceError.accessDenied
        }
        guard let calendar = store.defaultCalendarForNewEvents else {
            throw MeetingCalendarServiceError.noDefaultCalendar
        }

        func normalizedText(_ text: String?) -> String? {
            let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }

        let calendarEvent = EKEvent(eventStore: store)
        calendarEvent.calendar = calendar
        calendarEvent.title = normalizedText(title)
            ?? MeetingCalendarExportService.summary(for: event)
        calendarEvent.startDate = event.startDate
        calendarEvent.endDate = endDate
        calendarEvent.timeZone = TimeZone(
            identifier: event.recurrence?.anchorTimezoneId ?? event.localTimezoneId
        ) ?? .current
        calendarEvent.location = normalizedText(location)
        calendarEvent.url = url
        calendarEvent.notes = normalizedText(notes)
        calendarEvent.recurrenceRules = event.recurrence.flatMap {
            Self.recurrenceRule(for: $0, startDate: event.startDate)
        }.map { [$0] }

        if let leadTimeMinutes {
            calendarEvent.addAlarm(
                EKAlarm(relativeOffset: -Double(max(leadTimeMinutes, 0)) * 60)
            )
        }

        return MeetingCalendarEditorContext(
            eventStore: store,
            event: calendarEvent
        )
    }

    static func recurrenceRule(
        for recurrence: MeetingRecurrence,
        startDate: Date
    ) -> EKRecurrenceRule? {
        guard let interval = recurrence.frequency.weekInterval else {
            return nil
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: recurrence.anchorTimezoneId)
            ?? TimeZone(identifier: "UTC")!
        let weekdayValue = calendar.component(.weekday, from: startDate)
        let weekday = EKWeekday(rawValue: weekdayValue) ?? .sunday
        let dayOfWeek = EKRecurrenceDayOfWeek(weekday, weekNumber: 0)
        let recurrenceEnd = recurrence.endDate.map {
            EKRecurrenceEnd(end: $0)
        }

        return EKRecurrenceRule(
            recurrenceWith: .weekly,
            interval: interval,
            daysOfTheWeek: [dayOfWeek],
            daysOfTheMonth: nil,
            monthsOfTheYear: nil,
            weeksOfTheYear: nil,
            daysOfTheYear: nil,
            setPositions: nil,
            end: recurrenceEnd
        )
    }

    private func requestCalendarAccess() async -> Bool {
        switch accessStatus {
        case .fullAccess, .writeOnly:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                store.requestWriteOnlyAccessToEvents { granted, _ in
                    continuation.resume(returning: granted)
                }
            }
        case .denied, .restricted:
            return false
        }
    }
}
