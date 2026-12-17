import XCTest
@testable import offtime

final class MeetingSystemActionTests: XCTestCase {
    @MainActor
    func testCalendarIntegrationKeyIgnoresParticipantOrder() throws {
        let start = try XCTUnwrap(
            ISO8601DateFormatter().date(from: "2026-11-20T08:00:00Z")
        )
        let shanghai = MeetingCalendarParticipant(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai"
        )
        let london = MeetingCalendarParticipant(
            cityName: "伦敦",
            cityEn: "London",
            timezoneId: "Europe/London"
        )

        let first = MeetingCalendarEvent(
            uid: "first",
            startDate: start,
            durationMinutes: 60,
            localTimezoneId: "Asia/Shanghai",
            participants: [shanghai, london]
        )
        let reordered = MeetingCalendarEvent(
            uid: "second",
            startDate: start,
            durationMinutes: 60,
            localTimezoneId: "Asia/Shanghai",
            participants: [london, shanghai]
        )

        XCTAssertEqual(
            MeetingCalendarService.integrationKey(for: first),
            MeetingCalendarService.integrationKey(for: reordered)
        )
    }

    @MainActor
    func testCalendarDeepLinkUsesReferenceDateTimestamp() throws {
        let date = try XCTUnwrap(
            ISO8601DateFormatter().date(from: "2026-11-20T01:00:00Z")
        )
        let url = try XCTUnwrap(
            MeetingCalendarService.calendarDeepLink(for: date)
        )

        XCTAssertEqual(
            url.absoluteString,
            "calshow:\(Int(date.timeIntervalSinceReferenceDate.rounded()))"
        )
        XCTAssertNotEqual(
            url.absoluteString,
            "calshow:\(Int(date.timeIntervalSince1970.rounded()))"
        )
    }

    @MainActor
    func testCalendarIntegrationKeyChangesWhenRecurrenceChanges() throws {
        let start = try XCTUnwrap(
            ISO8601DateFormatter().date(from: "2026-11-20T08:00:00Z")
        )
        let participants = [
            MeetingCalendarParticipant(
                cityName: "上海",
                cityEn: "Shanghai",
                timezoneId: "Asia/Shanghai"
            )
        ]
        let single = MeetingCalendarEvent(
            uid: "single",
            startDate: start,
            durationMinutes: 60,
            localTimezoneId: "Asia/Shanghai",
            participants: participants
        )
        let weekly = MeetingCalendarEvent(
            uid: "weekly",
            startDate: start,
            durationMinutes: 60,
            localTimezoneId: "Asia/Shanghai",
            participants: participants,
            recurrence: MeetingRecurrence(
                frequency: .weekly,
                anchorTimezoneId: "Asia/Shanghai"
            )
        )
        let biweekly = MeetingCalendarEvent(
            uid: "biweekly",
            startDate: start,
            durationMinutes: 60,
            localTimezoneId: "Asia/Shanghai",
            participants: participants,
            recurrence: MeetingRecurrence(
                frequency: .biweekly,
                anchorTimezoneId: "Asia/Shanghai"
            )
        )

        XCTAssertNotEqual(
            MeetingCalendarService.integrationKey(for: single),
            MeetingCalendarService.integrationKey(for: weekly)
        )
        XCTAssertNotEqual(
            MeetingCalendarService.integrationKey(for: weekly),
            MeetingCalendarService.integrationKey(for: biweekly)
        )
    }

    @MainActor
    func testEventKitRuleUsesAnchorWeekdayIntervalAndEndDate() throws {
        let start = try XCTUnwrap(
            ISO8601DateFormatter().date(from: "2026-03-22T09:00:00Z")
        )
        let end = try XCTUnwrap(
            ISO8601DateFormatter().date(from: "2026-04-12T22:59:59Z")
        )
        let recurrence = MeetingRecurrence(
            frequency: .biweekly,
            anchorTimezoneId: "Europe/London",
            endDate: end
        )

        let rule = try XCTUnwrap(
            MeetingCalendarService.recurrenceRule(
                for: recurrence,
                startDate: start
            )
        )

        XCTAssertEqual(rule.frequency, .weekly)
        XCTAssertEqual(rule.interval, 2)
        XCTAssertEqual(rule.daysOfTheWeek?.first?.dayOfTheWeek, .sunday)
        XCTAssertEqual(rule.daysOfTheWeek?.first?.weekNumber, 0)
        XCTAssertEqual(rule.recurrenceEnd?.endDate, end)
    }
}
