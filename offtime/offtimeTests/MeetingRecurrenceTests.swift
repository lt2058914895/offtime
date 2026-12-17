import XCTest
@testable import offtime

@MainActor
final class MeetingRecurrenceTests: XCTestCase {
    private func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }

    private func localComponents(
        _ date: Date,
        timezoneId: String
    ) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timezoneId)!
        return calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: date
        )
    }

    func testWeeklyLondonMeetingKeepsNineAMAcrossSpringDST() {
        let start = date("2026-03-22T09:00:00Z")
        let recurrence = MeetingRecurrence(
            frequency: .weekly,
            anchorTimezoneId: "Europe/London"
        )

        let starts = MeetingRecurrenceCalculator.occurrenceStarts(
            startDate: start,
            durationMinutes: 60,
            recurrence: recurrence,
            after: date("2026-03-23T00:00:00Z"),
            limit: 2
        )

        XCTAssertEqual(starts.count, 2)
        XCTAssertEqual(starts[0], date("2026-03-29T08:00:00Z"))
        XCTAssertEqual(starts[1], date("2026-04-05T08:00:00Z"))

        let components = localComponents(
            starts[0],
            timezoneId: "Europe/London"
        )
        XCTAssertEqual(components.hour, 9)
        XCTAssertEqual(components.minute, 0)
    }

    func testBiweeklyNewYorkMeetingKeepsNineAMAcrossFallDST() {
        let start = date("2026-10-25T13:00:00Z")
        let recurrence = MeetingRecurrence(
            frequency: .biweekly,
            anchorTimezoneId: "America/New_York"
        )

        let next = MeetingRecurrenceCalculator.nextOccurrence(
            startDate: start,
            durationMinutes: 60,
            recurrence: recurrence,
            after: date("2026-10-26T00:00:00Z")
        )

        XCTAssertEqual(next, date("2026-11-08T14:00:00Z"))
        XCTAssertEqual(
            localComponents(
                try! XCTUnwrap(next),
                timezoneId: "America/New_York"
            ).hour,
            9
        )
    }

    func testFixedUTCRecurrenceDoesNotFollowLocalDST() {
        let start = date("2026-03-22T09:00:00Z")
        let recurrence = MeetingRecurrence(
            frequency: .weekly,
            anchorTimezoneId: "UTC"
        )

        let next = MeetingRecurrenceCalculator.nextOccurrence(
            startDate: start,
            durationMinutes: 60,
            recurrence: recurrence,
            after: date("2026-03-23T00:00:00Z")
        )

        XCTAssertEqual(next, date("2026-03-29T09:00:00Z"))
    }

    func testRecurrenceEndDateIsInclusiveAndStopsFutureOccurrences() {
        let start = date("2026-03-22T09:00:00Z")
        let end = date("2026-03-29T23:59:59Z")
        let recurrence = MeetingRecurrence(
            frequency: .weekly,
            anchorTimezoneId: "Europe/London",
            endDate: end
        )

        let starts = MeetingRecurrenceCalculator.occurrenceStarts(
            startDate: start,
            durationMinutes: 60,
            recurrence: recurrence,
            after: date("2026-03-20T00:00:00Z"),
            limit: 10
        )

        XCTAssertEqual(
            starts,
            [
                date("2026-03-22T09:00:00Z"),
                date("2026-03-29T08:00:00Z")
            ]
        )
        XCTAssertNil(
            MeetingRecurrenceCalculator.nextOccurrence(
                startDate: start,
                durationMinutes: 60,
                recurrence: recurrence,
                after: date("2026-03-30T00:00:00Z")
            )
        )
        XCTAssertEqual(
            MeetingRecurrenceCalculator.lastFinishedOccurrence(
                startDate: start,
                durationMinutes: 60,
                recurrence: recurrence,
                before: date("2026-04-10T00:00:00Z")
            ),
            date("2026-03-29T08:00:00Z")
        )
    }

    func testSingleMeetingIsUpcomingUntilItsEndAndFinishedAfterward() {
        let start = date("2026-12-15T10:00:00Z")
        let beforeEnd = date("2026-12-15T10:30:00Z")
        let afterEnd = date("2026-12-15T11:01:00Z")

        XCTAssertEqual(
            MeetingRecurrenceCalculator.nextOccurrence(
                startDate: start,
                durationMinutes: 60,
                recurrence: nil,
                after: beforeEnd
            ),
            start
        )
        XCTAssertNil(
            MeetingRecurrenceCalculator.nextOccurrence(
                startDate: start,
                durationMinutes: 60,
                recurrence: nil,
                after: afterEnd
            )
        )
        XCTAssertEqual(
            MeetingRecurrenceCalculator.lastFinishedOccurrence(
                startDate: start,
                durationMinutes: 60,
                recurrence: nil,
                before: afterEnd
            ),
            start
        )
    }

    func testEndOfDayUsesAnchorTimezone() {
        let endOfDay = MeetingRecurrenceCalculator.endOfDay(
            date("2026-03-29T12:00:00Z"),
            timezoneId: "Europe/London"
        )
        let components = localComponents(
            endOfDay,
            timezoneId: "Europe/London"
        )

        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 3)
        XCTAssertEqual(components.day, 29)
        XCTAssertEqual(components.hour, 23)
        XCTAssertEqual(components.minute, 59)
    }

    func testMeetingModelStoresAndClearsRecurrence() {
        let recurrence = MeetingRecurrence(
            frequency: .weekly,
            anchorTimezoneId: "Europe/London",
            endDate: date("2026-04-12T22:59:59Z")
        )
        let meeting = MeetingModel(
            startDate: date("2026-03-22T09:00:00Z"),
            durationMinutes: 60,
            localTimezoneId: "Europe/London",
            participantNames: ["London"],
            recurrence: recurrence
        )

        XCTAssertEqual(meeting.recurrence, recurrence)
        meeting.recurrence = MeetingRecurrence(
            frequency: .none,
            anchorTimezoneId: "UTC"
        )
        XCTAssertNil(meeting.recurrence)
        XCTAssertNil(meeting.recurrenceFrequencyRaw)
        XCTAssertNil(meeting.recurrenceAnchorTimezoneId)
        XCTAssertNil(meeting.recurrenceEndDate)
    }
}
