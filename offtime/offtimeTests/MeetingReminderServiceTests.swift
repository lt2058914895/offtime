import UserNotifications
import SwiftData
import XCTest
@testable import offtime

@MainActor
private final class MeetingNotificationCenterMock: UserNotificationCenterProtocol {
    var authorizationStatus: UNAuthorizationStatus = .authorized
    var requests: [UNNotificationRequest] = []
    var authorizationRequestCount = 0

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        authorizationRequestCount += 1
        return true
    }

    func add(_ request: UNNotificationRequest) async throws {
        requests.append(request)
    }

    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        requests
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) async {
        requests.removeAll { identifiers.contains($0.identifier) }
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) async {}

    func notificationAuthorizationStatus() async -> UNAuthorizationStatus {
        authorizationStatus
    }
}

private final class MeetingSoundProviderMock: ReminderSoundProviding {
    var requestedSounds: [ReminderSound] = []

    func notificationSound(for sound: ReminderSound) -> UNNotificationSound? {
        requestedSounds.append(sound)
        return UNNotificationSound(
            named: UNNotificationSoundName(rawValue: "\(sound.rawValue).caf")
        )
    }

    func fingerprint(for sound: ReminderSound) -> String {
        sound.rawValue
    }
}

@MainActor
final class MeetingReminderServiceTests: XCTestCase {
    func testMeetingModelSupportsNewScheduleMetadataAndLegacyDefault() {
        let meeting = MeetingModel(
            startDate: Date().addingTimeInterval(3_600),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海", "伦敦"],
            participantEnNames: ["Shanghai", "London"],
            participantTimezoneIds: ["Asia/Shanghai", "Europe/London"],
            title: "跨城市沟通",
            notes: "确认项目进度",
            reminderLeadTimeMinutes: 10,
            scheduleSource: .inAppReminder,
            notificationIdentifier: "notification-id"
        )

        XCTAssertEqual(meeting.scheduleSource, .inAppReminder)
        XCTAssertEqual(meeting.title, "跨城市沟通")
        XCTAssertEqual(meeting.reminderLeadTimeMinutes, 10)
        XCTAssertEqual(meeting.notificationIdentifier, "notification-id")

        let defaultSource = MeetingModel(
            startDate: Date(),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海"]
        )
        XCTAssertEqual(defaultSource.scheduleSource, .inAppReminder)
    }

    func testSystemCalendarScheduleDoesNotCreateNotification() async throws {
        let center = MeetingNotificationCenterMock()
        center.authorizationStatus = .notDetermined
        let service = MeetingReminderService(center: center)
        let meeting = MeetingModel(
            startDate: Date().addingTimeInterval(3_600),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海"],
            reminderLeadTimeMinutes: 10,
            scheduleSource: .systemCalendar
        )

        let identifier = try await service.schedule(for: meeting)

        XCTAssertNil(identifier)
        XCTAssertTrue(center.requests.isEmpty)
        XCTAssertEqual(center.authorizationRequestCount, 0)
    }

    func testSystemCalendarScheduleCancelsResidualNotification() async throws {
        let center = MeetingNotificationCenterMock()
        let service = MeetingReminderService(center: center)
        let meeting = MeetingModel(
            startDate: Date().addingTimeInterval(3_600),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海"],
            reminderLeadTimeMinutes: 10,
            scheduleSource: .systemCalendar
        )
        center.requests = [
            UNNotificationRequest(
                identifier: MeetingReminderService.notificationIdentifier(for: meeting.id),
                content: UNMutableNotificationContent(),
                trigger: nil
            )
        ]

        let identifier = try await service.schedule(for: meeting)

        XCTAssertNil(identifier)
        XCTAssertTrue(center.requests.isEmpty)
    }

    func testRescheduleAllCleansSystemCalendarNotificationsWhenAuthorizationDenied() async throws {
        let container = try ModelContainer(
            for: MeetingModel.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let center = MeetingNotificationCenterMock()
        center.authorizationStatus = .denied
        let service = MeetingReminderService(center: center)
        let meeting = MeetingModel(
            startDate: Date().addingTimeInterval(3_600),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海"],
            reminderLeadTimeMinutes: 10,
            scheduleSource: .systemCalendar,
            notificationIdentifier: "stale-notification"
        )
        context.insert(meeting)
        try context.save()
        center.requests = [
            UNNotificationRequest(
                identifier: MeetingReminderService.notificationIdentifier(for: meeting.id),
                content: UNMutableNotificationContent(),
                trigger: nil
            )
        ]

        let report = await service.rescheduleAll(in: container)

        XCTAssertTrue(report.skippedForAuthorization)
        XCTAssertTrue(center.requests.isEmpty)
        XCTAssertNil(meeting.notificationIdentifier)
    }

    func testInAppScheduleCreatesAndCancelsLocalNotification() async throws {
        let center = MeetingNotificationCenterMock()
        let soundProvider = MeetingSoundProviderMock()
        let service = MeetingReminderService(
            center: center,
            soundProvider: soundProvider,
            resolvedSound: { .gentleMarimba }
        )
        let meeting = MeetingModel(
            startDate: Date().addingTimeInterval(3_600),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海", "伦敦"],
            participantEnNames: ["Shanghai", "London"],
            participantTimezoneIds: ["Asia/Shanghai", "Europe/London"],
            title: "跨城市沟通",
            notes: "确认项目进度",
            reminderLeadTimeMinutes: 10,
            scheduleSource: .inAppReminder
        )

        let identifier = try await service.schedule(for: meeting)
        let expectedIdentifier = MeetingReminderService.notificationIdentifier(for: meeting.id)

        XCTAssertEqual(identifier, expectedIdentifier)
        XCTAssertEqual(center.requests.count, 1)
        XCTAssertEqual(center.requests.first?.identifier, expectedIdentifier)
        XCTAssertEqual(center.requests.first?.content.title, "跨城市沟通")
        let reminderStatus = LocalizedCountText.message(
            singularKey: "meeting.reminder.body.minutesRemaining.one",
            pluralKey: "meeting.reminder.body.minutesRemaining.many",
            count: 10
        )
        XCTAssertEqual(
            center.requests.first?.content.body,
            "\(reminderStatus)\n确认项目进度"
        )
        XCTAssertEqual(soundProvider.requestedSounds, [.gentleMarimba])
        XCTAssertEqual(
            center.requests.first?.content.userInfo["reminderSoundID"] as? String,
            ReminderSound.gentleMarimba.rawValue
        )

        let trigger = try XCTUnwrap(
            center.requests.first?.trigger as? UNTimeIntervalNotificationTrigger
        )
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.timeInterval, 3_000, accuracy: 3)

        await service.cancel(for: meeting.id)
        XCTAssertTrue(center.requests.isEmpty)
    }

    func testMeetingStartedReminderUsesStartedBodyAndNotes() async throws {
        let center = MeetingNotificationCenterMock()
        let service = MeetingReminderService(
            center: center,
            resolvedSound: { .system }
        )
        let meeting = MeetingModel(
            startDate: Date().addingTimeInterval(3_600),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海"],
            title: "项目沟通",
            notes: "打开会议链接",
            reminderLeadTimeMinutes: 0
        )

        _ = try await service.schedule(for: meeting)
        XCTAssertEqual(
            center.requests.first?.content.body,
            "\(String(localized: "meeting.reminder.body.started"))\n打开会议链接"
        )
    }

    func testMeetingWithoutReminderDoesNotScheduleOrRequestAuthorization() async throws {
        let center = MeetingNotificationCenterMock()
        center.authorizationStatus = .notDetermined
        let service = MeetingReminderService(center: center)
        let meeting = MeetingModel(
            startDate: Date().addingTimeInterval(3_600),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海"],
            reminderLeadTimeMinutes: nil
        )

        let identifier = try await service.schedule(for: meeting)
        XCTAssertNil(identifier)
        XCTAssertTrue(center.requests.isEmpty)
        XCTAssertEqual(center.authorizationRequestCount, 0)
    }

    func testReminderTimingRejectsOptionsThatHaveAlreadyPassed() {
        let now = Date()
        let meetingStart = now.addingTimeInterval(20 * 60)

        XCTAssertFalse(
            MeetingReminderTiming.isAvailable(
                startDate: meetingStart,
                leadTimeMinutes: 30,
                now: now
            )
        )
        XCTAssertTrue(
            MeetingReminderTiming.isAvailable(
                startDate: meetingStart,
                leadTimeMinutes: 15,
                now: now
            )
        )
        XCTAssertTrue(
            MeetingReminderTiming.isAvailable(
                startDate: meetingStart,
                leadTimeMinutes: 0,
                now: now
            )
        )
    }

    func testPastReminderDoesNotCreateNotification() async {
        let center = MeetingNotificationCenterMock()
        let service = MeetingReminderService(center: center)
        let meeting = MeetingModel(
            startDate: Date().addingTimeInterval(20 * 60),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海"],
            reminderLeadTimeMinutes: 30
        )

        do {
            _ = try await service.schedule(for: meeting)
            XCTFail("Expected the past reminder to be rejected")
        } catch let error as MeetingReminderServiceError {
            XCTAssertEqual(error, .reminderDatePassed)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertTrue(center.requests.isEmpty)
    }

    func testRescheduleAllRefreshesOnlyUpcomingInAppReminders() async throws {
        let container = try ModelContainer(
            for: MeetingModel.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let center = MeetingNotificationCenterMock()
        let soundProvider = MeetingSoundProviderMock()
        let service = MeetingReminderService(
            center: center,
            soundProvider: soundProvider,
            resolvedSound: { .alarm }
        )
        let upcoming = MeetingModel(
            startDate: Date().addingTimeInterval(3_600),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海"],
            reminderLeadTimeMinutes: 10
        )
        let noReminder = MeetingModel(
            startDate: Date().addingTimeInterval(3_600),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海"],
            reminderLeadTimeMinutes: nil
        )
        context.insert(upcoming)
        context.insert(noReminder)
        try context.save()

        let report = await service.rescheduleAll(in: container)
        XCTAssertEqual(report.scheduledCount, 1)
        XCTAssertEqual(center.requests.count, 1)
        XCTAssertEqual(
            center.requests.first?.identifier,
            MeetingReminderService.notificationIdentifier(for: upcoming.id)
        )
        XCTAssertNil(upcoming.notificationIdentifier)
        XCTAssertEqual(soundProvider.requestedSounds, [.alarm])
    }

    func testRecurringMeetingSchedulesMultipleOccurrencesAndCancelsAll() async throws {
        let center = MeetingNotificationCenterMock()
        let service = MeetingReminderService(
            center: center,
            resolvedSound: { .system }
        )
        let meeting = MeetingModel(
            startDate: Date().addingTimeInterval(3_600),
            durationMinutes: 30,
            localTimezoneId: "Europe/London",
            participantNames: ["伦敦"],
            participantEnNames: ["London"],
            participantTimezoneIds: ["Europe/London"],
            reminderLeadTimeMinutes: 10,
            recurrence: MeetingRecurrence(
                frequency: .weekly,
                anchorTimezoneId: "Europe/London"
            )
        )

        let firstIdentifier = try await service.schedule(for: meeting)

        XCTAssertEqual(
            center.requests.count,
            MeetingReminderService.recurringNotificationCount
        )
        XCTAssertEqual(
            Set(center.requests.map(\.identifier)).count,
            MeetingReminderService.recurringNotificationCount
        )
        XCTAssertEqual(firstIdentifier, center.requests.first?.identifier)
        XCTAssertTrue(
            center.requests.allSatisfy {
                MeetingReminderService.isNotificationIdentifier(
                    $0.identifier,
                    ownedBy: meeting.id
                )
            }
        )
        XCTAssertNotEqual(
            firstIdentifier,
            MeetingReminderService.notificationIdentifier(for: meeting.id)
        )

        let firstTrigger = try XCTUnwrap(
            center.requests.first?.trigger as? UNTimeIntervalNotificationTrigger
        )
        XCTAssertEqual(firstTrigger.timeInterval, 3_000, accuracy: 3)

        await service.cancel(for: meeting.id)
        XCTAssertTrue(center.requests.isEmpty)
    }

    func testRescheduleAllReplenishesRecurringMeetingWhoseBaseDateHasPassed() async throws {
        let container = try ModelContainer(
            for: MeetingModel.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let center = MeetingNotificationCenterMock()
        let service = MeetingReminderService(
            center: center,
            resolvedSound: { .system }
        )
        let meeting = MeetingModel(
            startDate: Date().addingTimeInterval(-10 * 24 * 60 * 60),
            durationMinutes: 30,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海"],
            reminderLeadTimeMinutes: 10,
            recurrence: MeetingRecurrence(
                frequency: .weekly,
                anchorTimezoneId: "Asia/Shanghai"
            )
        )
        context.insert(meeting)
        try context.save()

        let report = await service.rescheduleAll(in: container)

        XCTAssertEqual(report.scheduledCount, 1)
        XCTAssertEqual(
            center.requests.count,
            MeetingReminderService.recurringNotificationCount
        )
        XCTAssertNil(meeting.notificationIdentifier)
    }

    func testRescheduleAllRemovesNotificationsForDeletedMeetings() async throws {
        let container = try ModelContainer(
            for: MeetingModel.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let center = MeetingNotificationCenterMock()
        let service = MeetingReminderService(
            center: center,
            resolvedSound: { .system }
        )
        let deletedMeetingID = UUID()
        center.requests = [
            UNNotificationRequest(
                identifier: MeetingReminderService.notificationIdentifier(
                    for: deletedMeetingID
                ),
                content: UNMutableNotificationContent(),
                trigger: nil
            )
        ]

        _ = await service.rescheduleAll(in: container)

        XCTAssertTrue(center.requests.isEmpty)
    }

}
