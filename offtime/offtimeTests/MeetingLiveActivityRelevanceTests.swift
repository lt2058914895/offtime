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

    func testParticipantDecodeSupportsLegacyPayloadWithoutCustomName() throws {
        let legacyJSON = """
        {
          "cityName": "上海",
          "cityEn": "Shanghai",
          "timezoneId": "Asia/Shanghai"
        }
        """

        let participant = try JSONDecoder().decode(
            MeetingLiveActivityParticipant.self,
            from: Data(legacyJSON.utf8)
        )

        XCTAssertEqual(participant.cityName, "上海")
        XCTAssertEqual(participant.timezoneId, "Asia/Shanghai")
        XCTAssertNil(participant.customName)
        XCTAssertFalse(participant.isLocal)
    }

    func testParticipantCustomNameRoundTripsThroughJSON() throws {
        let participant = MeetingLiveActivityParticipant(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            customName: "  家  人  ",
            isLocal: true
        )

        let data = try JSONEncoder().encode(participant)
        let decoded = try JSONDecoder().decode(
            MeetingLiveActivityParticipant.self,
            from: data
        )

        XCTAssertEqual(decoded.customName, "家 人")
        XCTAssertTrue(decoded.isLocal)
        XCTAssertEqual(decoded, participant)
    }

    func testNonLocalPrefixFiltersLocalCityBeforeApplyingLimit() {
        let participants = [
            MeetingLiveActivityParticipant(
                cityName: "上海",
                cityEn: "Shanghai",
                timezoneId: "Asia/Shanghai",
                isLocal: true
            ),
            MeetingLiveActivityParticipant(
                cityName: "上海",
                cityEn: "Shanghai",
                timezoneId: "Asia/Shanghai",
                customName: "妈妈",
                isLocal: false
            ),
            MeetingLiveActivityParticipant(
                cityName: "伦敦",
                cityEn: "London",
                timezoneId: "Europe/London",
                isLocal: false
            ),
            MeetingLiveActivityParticipant(
                cityName: "纽约",
                cityEn: "New York",
                timezoneId: "America/New_York",
                isLocal: false
            )
        ]

        let result = participants.nonLocalPrefix(2)

        XCTAssertEqual(result.map(\.customName), ["妈妈", nil] as [String?])
        XCTAssertEqual(result.map(\.cityName), ["上海", "伦敦"])
        XCTAssertTrue(result.allSatisfy { !$0.isLocal })
    }

    func testNonLocalPrefixFiltersInvalidTimezonesBeforeApplyingLimit() {
        let participants = [
            MeetingLiveActivityParticipant(
                cityName: "上海",
                cityEn: "Shanghai",
                timezoneId: "Asia/Shanghai",
                isLocal: true
            ),
            MeetingLiveActivityParticipant(
                cityName: "未知城市",
                cityEn: "Unknown",
                timezoneId: "Invalid/Timezone",
                isLocal: false
            ),
            MeetingLiveActivityParticipant(
                cityName: "无时区",
                cityEn: "No Timezone",
                timezoneId: nil,
                isLocal: false
            ),
            MeetingLiveActivityParticipant(
                cityName: "伦敦",
                cityEn: "London",
                timezoneId: "Europe/London",
                isLocal: false
            ),
            MeetingLiveActivityParticipant(
                cityName: "纽约",
                cityEn: "New York",
                timezoneId: "America/New_York",
                isLocal: false
            )
        ]

        let result = participants.nonLocalPrefix(2)

        XCTAssertEqual(result.map(\.cityName), ["伦敦", "纽约"])
        XCTAssertTrue(result.allSatisfy { $0.hasValidTimezone })
    }

    func testMeetingModelUsesPersistedLocalFlagsInsteadOfTimezoneMatching() {
        let meeting = MeetingModel(
            startDate: now,
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海", "上海"],
            participantEnNames: ["Shanghai", "Shanghai"],
            participantTimezoneIds: ["Asia/Shanghai", "Asia/Shanghai"],
            participantLocalFlags: [true, false]
        )

        XCTAssertTrue(meeting.isLocalParticipant(at: 0))
        XCTAssertFalse(meeting.isLocalParticipant(at: 1))
        XCTAssertEqual(
            meeting.calendarEvent.participants.map(\.isLocal),
            [true, false]
        )
    }

    func testLegacyMeetingFallsBackToFirstParticipantAsLocal() {
        let meeting = MeetingModel(
            startDate: now,
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海", "伦敦"],
            participantEnNames: ["Shanghai", "London"],
            participantTimezoneIds: ["Asia/Shanghai", "Europe/London"]
        )

        XCTAssertTrue(meeting.isLocalParticipant(at: 0))
        XCTAssertFalse(meeting.isLocalParticipant(at: 1))
    }
}
