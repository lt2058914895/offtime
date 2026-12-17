import EventKit
import Foundation

enum MeetingCalendarWriteResult: Equatable {
    case created
    case updated
}

enum MeetingCalendarEventStatus: Equatable {
    case available
    case missing
    case notTracked
    case accessDenied
}

enum MeetingCalendarDeleteResult: Equatable {
    case deleted
    case alreadyMissing
    case notTracked
}

enum MeetingCalendarServiceError: LocalizedError, Equatable {
    case accessDenied
    case noDefaultCalendar
    case invalidTimeRange
    case saveFailed
    case deleteFailed

    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return AppDisplay.text("meeting.calendar.error.access", AppDisplay.name)
        case .noDefaultCalendar:
            return String(localized: "meeting.calendar.error.noCalendar")
        case .invalidTimeRange:
            return String(localized: "meeting.calendar.error.invalidTime")
        case .saveFailed:
            return String(localized: "meeting.calendar.error.save")
        case .deleteFailed:
            return String(localized: "meeting.calendar.error.delete")
        }
    }

    var requiresSettingsAction: Bool {
        self == .accessDenied
    }
}

@MainActor
final class MeetingCalendarService {
    static let shared = MeetingCalendarService()

    private let store = EKEventStore()
    private let eventIdentifiersKey = "meeting.calendar.eventIdentifiers.v1"
    private var sessionEvents: [String: EKEvent] = [:]

    private init() {}

    func save(
        event: MeetingCalendarEvent,
        replacingIntegrationKey: String? = nil,
        integrationKeyOverride: String? = nil,
        title: String? = nil,
        location: String? = nil,
        notes: String? = nil,
        url: URL? = nil,
        leadTimeMinutes: Int?
    ) async throws -> MeetingCalendarWriteResult {
        guard event.startDate < event.startDate.addingTimeInterval(
            Double(event.durationMinutes) * 60
        ) else {
            throw MeetingCalendarServiceError.invalidTimeRange
        }
        guard hasCalendarAccess else {
            throw MeetingCalendarServiceError.accessDenied
        }
        guard let calendar = store.defaultCalendarForNewEvents else {
            throw MeetingCalendarServiceError.noDefaultCalendar
        }

        let integrationKey = integrationKeyOverride ?? Self.integrationKey(for: event)
        let lookupIntegrationKey = replacingIntegrationKey ?? integrationKey
        var identifiers = storedEventIdentifiers()
        let existing = sessionEvents[lookupIntegrationKey]
            ?? identifiers[lookupIntegrationKey].flatMap(store.event(withIdentifier:))
        let existingHadRecurrence = existing?.recurrenceRules?.isEmpty == false

        let calendarEvent = existing ?? EKEvent(eventStore: store)
        if existing == nil || calendarEvent.calendar == nil {
            calendarEvent.calendar = calendar
        }
        calendarEvent.title = title.flatMap {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
        } ?? MeetingCalendarExportService.summary(for: event)
        calendarEvent.startDate = event.startDate
        calendarEvent.endDate = event.startDate.addingTimeInterval(
            Double(event.durationMinutes) * 60
        )
        let recurrenceTimeZone = TimeZone(
            identifier: event.recurrence?.anchorTimezoneId ?? event.localTimezoneId
        ) ?? .current
        calendarEvent.timeZone = recurrenceTimeZone
        calendarEvent.location = location?.trimmingCharacters(in: .whitespacesAndNewlines)
        calendarEvent.url = url
        calendarEvent.notes = notes ?? MeetingCalendarExportService.description(
            for: event,
            locale: .current
        )
        calendarEvent.recurrenceRules = event.recurrence.flatMap {
            Self.recurrenceRule(for: $0, startDate: event.startDate)
        }.map { [$0] }

        calendarEvent.alarms?.forEach(calendarEvent.removeAlarm)
        if let leadTimeMinutes {
            calendarEvent.addAlarm(
                EKAlarm(relativeOffset: -Double(max(leadTimeMinutes, 0)) * 60)
            )
        }

        do {
            let usesRecurringSpan = existingHadRecurrence || event.recurrence != nil
            try store.save(
                calendarEvent,
                span: usesRecurringSpan ? .futureEvents : .thisEvent,
                commit: true
            )
        } catch {
            throw MeetingCalendarServiceError.saveFailed
        }

        let result: MeetingCalendarWriteResult = existing == nil ? .created : .updated
        if lookupIntegrationKey != integrationKey {
            identifiers.removeValue(forKey: lookupIntegrationKey)
            sessionEvents.removeValue(forKey: lookupIntegrationKey)
        }
        identifiers[integrationKey] = calendarEvent.eventIdentifier
        UserDefaults.standard.set(identifiers, forKey: eventIdentifiersKey)
        sessionEvents[integrationKey] = calendarEvent
        return result
    }

    func eventStatus(for event: MeetingCalendarEvent) async -> MeetingCalendarEventStatus {
        let integrationKey = Self.integrationKey(for: event)
        guard let identifier = storedEventIdentifiers()[integrationKey] else {
            return .notTracked
        }

        guard hasCalendarAccess else {
            return .accessDenied
        }

        if store.event(withIdentifier: identifier) != nil {
            return .available
        }

        clearStoredEvent(for: integrationKey)
        return .missing
    }

    func deleteSavedEvent(
        for event: MeetingCalendarEvent
    ) async throws -> MeetingCalendarDeleteResult {
        let integrationKey = Self.integrationKey(for: event)
        guard let identifier = storedEventIdentifiers()[integrationKey] else {
            return .notTracked
        }
        guard hasCalendarAccess else {
            throw MeetingCalendarServiceError.accessDenied
        }
        guard let calendarEvent = store.event(withIdentifier: identifier) else {
            clearStoredEvent(for: integrationKey)
            return .alreadyMissing
        }
        guard calendarEvent.calendar?.allowsContentModifications == true else {
            throw MeetingCalendarServiceError.deleteFailed
        }

        do {
            let span: EKSpan = event.recurrence != nil ? .futureEvents : .thisEvent
            try store.remove(calendarEvent, span: span, commit: true)
        } catch {
            throw MeetingCalendarServiceError.deleteFailed
        }

        clearStoredEvent(for: integrationKey)
        return .deleted
    }

    /// 仅在用户主动选择“添加到日历”时调用。
    func requestAccessIfNeeded() async -> Bool {
        await requestCalendarAccess()
    }

    static func integrationKey(for event: MeetingCalendarEvent) -> String {
        let participants = event.participants.map {
            "\(CityIdentity.normalizedEnglishName($0.cityEn))|\($0.timezoneId ?? "")"
        }.sorted()
        var components = [
            String(format: "%.0f", event.startDate.timeIntervalSince1970),
            String(event.durationMinutes),
            event.localTimezoneId,
            participants.joined(separator: ",")
        ]
        if let recurrence = event.recurrence {
            let endTimestamp = recurrence.endDate
                .map { String(format: "%.0f", $0.timeIntervalSince1970) }
                ?? "none"
            components.append(
                "\(recurrence.frequency.rawValue)|\(recurrence.anchorTimezoneId)|\(endTimestamp)"
            )
        }
        return components.joined(separator: "#")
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

    /// Calendar 的 `calshow` 链接使用 Apple 参考日期（2001-01-01 UTC），不是 Unix 时间戳。
    static func calendarDeepLink(for date: Date) -> URL? {
        let referenceTimestamp = Int(date.timeIntervalSinceReferenceDate.rounded())
        return URL(string: "calshow:\(referenceTimestamp)")
    }

    private var hasCalendarAccess: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        return status == .fullAccess
    }

    private func requestCalendarAccess() async -> Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            return true
        case .writeOnly:
            return await withCheckedContinuation { continuation in
                store.requestFullAccessToEvents { granted, _ in
                    continuation.resume(returning: granted)
                }
            }
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                store.requestFullAccessToEvents { granted, _ in
                    continuation.resume(returning: granted)
                }
            }
        case .denied, .restricted:
            return false
        case .authorized:
            return true
        @unknown default:
            return false
        }
    }

    private func storedEventIdentifiers() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: eventIdentifiersKey) as? [String: String] ?? [:]
    }

    private func clearStoredEvent(for integrationKey: String) {
        var identifiers = storedEventIdentifiers()
        identifiers.removeValue(forKey: integrationKey)
        UserDefaults.standard.set(identifiers, forKey: eventIdentifiersKey)
        sessionEvents.removeValue(forKey: integrationKey)
    }
}
