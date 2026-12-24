import XCTest
@testable import offtime

final class MeetingSystemActionTests: XCTestCase {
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
