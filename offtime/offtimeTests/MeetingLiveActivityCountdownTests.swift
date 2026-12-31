import XCTest
@testable import offtime

final class MeetingLiveActivityCountdownTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-17T08:00:00Z")!

    func testTwentyFourHoursIsTheBoundaryForDayDisplay() {
        let justUnder = now.addingTimeInterval(
            MeetingLiveActivityCountdown.preciseThreshold - 1
        )
        let boundary = now.addingTimeInterval(
            MeetingLiveActivityCountdown.preciseThreshold
        )

        XCTAssertFalse(
            MeetingLiveActivityCountdown.shouldShowDays(
                until: justUnder,
                now: now
            )
        )
        XCTAssertTrue(
            MeetingLiveActivityCountdown.shouldShowDays(
                until: boundary,
                now: now
            )
        )
        XCTAssertEqual(
            MeetingLiveActivityCountdown.components(
                until: boundary,
                now: now
            ),
            MeetingCountdownParts(days: 1, hours: 0, minutes: 0)
        )
    }

    func testMultiDayCountdownDropsSecondsAndKeepsDaysHoursMinutes() {
        let offsetSeconds: TimeInterval = 192_659
        let start = now.addingTimeInterval(offsetSeconds)

        XCTAssertEqual(
            MeetingLiveActivityCountdown.components(
                until: start,
                now: now
            ),
            MeetingCountdownParts(days: 2, hours: 5, minutes: 30)
        )
    }

    func testStartedMeetingDoesNotUseDayDisplay() {
        let start = now.addingTimeInterval(-3_600)

        XCTAssertFalse(
            MeetingLiveActivityCountdown.shouldShowDays(
                until: start,
                now: now
            )
        )
        XCTAssertEqual(
            MeetingLiveActivityCountdown.components(
                until: start,
                now: now
            ),
            MeetingCountdownParts(days: 0, hours: 0, minutes: 0)
        )
    }
}
