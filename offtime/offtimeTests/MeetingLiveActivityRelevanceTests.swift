import XCTest
@testable import offtime

@MainActor
final class MeetingLiveActivityRelevanceTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-17T08:00:00Z")!

    func testOnlyInAppRemindersSupportLiveActivities() {
        let inAppMeeting = MeetingModel(
            startDate: now.addingTimeInterval(30 * 60),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海"],
            scheduleSource: .inAppReminder
        )
        let calendarMeeting = MeetingModel(
            startDate: now.addingTimeInterval(30 * 60),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海"],
            scheduleSource: .systemCalendar
        )

        XCTAssertTrue(
            MeetingLiveActivityService.supportsLiveActivity(for: inAppMeeting)
        )
        XCTAssertFalse(
            MeetingLiveActivityService.supportsLiveActivity(for: calendarMeeting)
        )
    }

    func testNearerMeetingGetsHigherRelevanceScore() {
        let soon = MeetingLiveActivityService.relevanceScore(
            forStartDate: now.addingTimeInterval(30 * 60),
            now: now
        )
        let laterToday = MeetingLiveActivityService.relevanceScore(
            forStartDate: now.addingTimeInterval(2 * 60 * 60),
            now: now
        )
        let nextWeek = MeetingLiveActivityService.relevanceScore(
            forStartDate: now.addingTimeInterval(7 * 24 * 60 * 60),
            now: now
        )

        XCTAssertGreaterThan(soon, laterToday)
        XCTAssertGreaterThan(laterToday, nextWeek)
        XCTAssertGreaterThan(nextWeek, 0)
        XCTAssertLessThanOrEqual(soon, 1)
    }

    func testOngoingMeetingReceivesMaximumRelevanceScore() {
        let ongoing = MeetingLiveActivityService.relevanceScore(
            forStartDate: now.addingTimeInterval(-30 * 60),
            now: now
        )
        let upcoming = MeetingLiveActivityService.relevanceScore(
            forStartDate: now.addingTimeInterval(60),
            now: now
        )

        XCTAssertEqual(ongoing, 1.0)
        XCTAssertLessThan(upcoming, ongoing)
    }
}
