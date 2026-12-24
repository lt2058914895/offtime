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

struct MeetingCalendarEditorContext: Identifiable {
    let id = UUID()
    let eventStore: EKEventStore
    let event: EKEvent
}

@MainActor
final class MeetingCalendarService {
    static let shared = MeetingCalendarService()
    private static let legacyEventIdentifiersKey = "meeting.calendar.eventIdentifiers.v1"

    private let store = EKEventStore()

    private init() {}

    static func clearLegacyTrackingData() {
        UserDefaults.standard.removeObject(forKey: legacyEventIdentifiersKey)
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
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .writeOnly, .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                store.requestWriteOnlyAccessToEvents { granted, _ in
                    continuation.resume(returning: granted)
                }
            }
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }
}
