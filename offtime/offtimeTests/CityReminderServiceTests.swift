import SwiftData
import UserNotifications
import XCTest
@testable import offtime

@MainActor
private final class MockNotificationCenter: UserNotificationCenterProtocol {
    var requestAuthorizationResult = true
    var authorizationStatus: UNAuthorizationStatus = .authorized
    var requests: [UNNotificationRequest] = []
    var addError: Error?
    private(set) var removedPendingIdentifiers: [[String]] = []
    private(set) var removedDeliveredIdentifiers: [[String]] = []

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        requestAuthorizationResult
    }

    func add(_ request: UNNotificationRequest) async throws {
        if let addError {
            throw addError
        }
        requests.removeAll { $0.identifier == request.identifier }
        requests.append(request)
    }

    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        requests
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) async {
        removedPendingIdentifiers.append(identifiers)
        requests.removeAll { identifiers.contains($0.identifier) }
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) async {
        removedDeliveredIdentifiers.append(identifiers)
    }

    func notificationAuthorizationStatus() async -> UNAuthorizationStatus {
        authorizationStatus
    }
}

@MainActor
private final class ReminderSoundBox {
    var value: ReminderSound = .system
}

@MainActor
final class CityReminderServiceTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: CityModel.self, ReminderModel.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = container.mainContext
    }

    override func tearDownWithError() throws {
        container = nil
        context = nil
    }

    func testAddReminderPersistsModelAndSchedulesDailyNotification() async throws {
        let mock = MockNotificationCenter()
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)
        let cityID = UUID()

        let group = try await service.addReminder(
            cityID: cityID,
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 30,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 30
        )

        let models = try context.fetch(FetchDescriptor<ReminderModel>())
        XCTAssertEqual(models.count, 1)
        XCTAssertEqual(models.first?.toGroup(), group)
        XCTAssertEqual(mock.requests.map(\.identifier), ["\(group.id)-daily"])
        XCTAssertEqual(
            mock.requests.first?.content.userInfo["weekdayPolicy"] as? String,
            CityReminderWeekdayPolicy.everyDay.rawValue
        )
    }

    func testAddReminderSupportsHalfHourTriggerAndPersistsMinutes() async throws {
        let mock = MockNotificationCenter()
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)

        let group = try await service.addReminder(
            cityID: UUID(),
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 30,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 30
        )

        XCTAssertEqual(group.triggerMinutes, 9 * 60 + 30)
        XCTAssertEqual(group.targetMinutes, 10 * 60 + 30)
        let model = try XCTUnwrap(try context.fetch(FetchDescriptor<ReminderModel>()).first)
        XCTAssertEqual(model.minute, 30)
        XCTAssertEqual(model.targetMinute, 30)

        let trigger = try XCTUnwrap(
            mock.requests.first?.trigger as? UNCalendarNotificationTrigger
        )
        XCTAssertEqual(trigger.dateComponents.hour, 9)
        XCTAssertEqual(trigger.dateComponents.minute, 30)
    }

    func testAddReminderRejectsTimeOutsideThirtyMinuteGrid() async throws {
        let mock = MockNotificationCenter()
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)

        do {
            _ = try await service.addReminder(
                cityID: UUID(),
                cityName: "上海",
                timezoneId: "Asia/Shanghai",
                hour: 9,
                minute: 15,
                weekdayPolicy: .everyDay,
                targetTimezoneId: "Asia/Tokyo",
                targetHour: 10,
                targetMinute: 0
            )
            XCTFail("Expected invalid time")
        } catch {
            XCTAssertEqual(error as? CityReminderError, .invalidTime)
        }

        XCTAssertTrue(try context.fetch(FetchDescriptor<ReminderModel>()).isEmpty)
        XCTAssertTrue(mock.requests.isEmpty)
    }

    func testAddReminderRejectsInvalidTargetTime() async throws {
        let mock = MockNotificationCenter()
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)

        do {
            _ = try await service.addReminder(
                cityID: UUID(),
                cityName: "上海",
                timezoneId: "Asia/Shanghai",
                hour: 9,
                minute: 0,
                weekdayPolicy: .everyDay,
                targetTimezoneId: "Asia/Tokyo",
                targetHour: 10,
                targetMinute: 60
            )
            XCTFail("Expected invalid target time")
        } catch {
            XCTAssertEqual(error as? CityReminderError, .invalidTime)
        }

        XCTAssertTrue(try context.fetch(FetchDescriptor<ReminderModel>()).isEmpty)
        XCTAssertTrue(mock.requests.isEmpty)
    }

    func testScheduledTargetTimeFollowsNextOccurrenceAcrossDST() async throws {
        let cityID = insertCity(
            cityName: "纽约",
            cityEn: "New York",
            timezoneId: "America/New_York"
        )
        let beforeDST = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 3,
            day: 7,
            hour: 8,
            minute: 0
        )
        let afterDST = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 3,
            day: 9,
            hour: 8,
            minute: 0
        )
        let mock = MockNotificationCenter()
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            now: { beforeDST }
        )

        _ = try await service.addReminder(
            cityID: cityID,
            cityName: "纽约",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "America/New_York",
            targetHour: 20,
            targetMinute: 0
        )

        XCTAssertEqual(mock.requests.first?.content.userInfo["targetHour"] as? Int, 20)

        let refreshedService = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            now: { afterDST }
        )
        await refreshedService.synchronize()

        XCTAssertEqual(mock.requests.first?.content.userInfo["targetHour"] as? Int, 21)
        XCTAssertEqual(mock.requests.first?.content.userInfo["targetMinute"] as? Int, 0)
    }

    func testLegacyWeekdaysOnlyModelFallsBackToBothCitiesPolicy() throws {
        let reminder = ReminderModel(
            cityID: UUID(),
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .bothCities,
            targetTimezoneId: "America/Los_Angeles",
            targetHour: 18,
            targetMinute: 0
        )
        reminder.weekdayPolicyRaw = nil
        reminder.weekdaysOnly = true

        XCTAssertEqual(reminder.toGroup().weekdayPolicy, .bothCities)
    }

    func testAddReminderPersistsActualTriggerCityName() async throws {
        let mock = MockNotificationCenter()
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)

        let group = try await service.addReminder(
            cityID: UUID(),
            cityName: "纽约",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .currentCity,
            targetTimezoneId: "America/New_York",
            targetHour: 21,
            targetMinute: 0,
            triggerCityName: "上海",
            triggerCityEn: "Shanghai"
        )

        let models = try context.fetch(FetchDescriptor<ReminderModel>())
        XCTAssertEqual(models.first?.triggerCityName, "上海")
        XCTAssertEqual(models.first?.triggerCityEn, "Shanghai")

        let request = try XCTUnwrap(mock.requests.first)
        let scheduledGroup = try XCTUnwrap(CityReminderService.group(from: request))
        XCTAssertEqual(scheduledGroup.triggerCityName, "上海")
        XCTAssertEqual(scheduledGroup.triggerCityEn, "Shanghai")
        XCTAssertEqual(scheduledGroup.id, group.id)
    }

    func testWeekdayReminderPersistsOneModelAndSchedulesFiveNotifications() async throws {
        let mock = MockNotificationCenter()
        let cityID = insertCity(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "Europe/London"
        )
        let fixedNow = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 23,
            hour: 10,
            minute: 0
        )
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            now: { fixedNow },
            localWorkdays: { .mondayToFriday }
        )

        let group = try await service.addReminder(
            cityID: cityID,
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 10,
            minute: 0,
            weekdayPolicy: .bothCities,
            targetTimezoneId: "Europe/London",
            targetHour: 3,
            targetMinute: 0
        )

        XCTAssertEqual(try context.fetch(FetchDescriptor<ReminderModel>()).count, 1)
        XCTAssertEqual(mock.requests.count, 5)
        XCTAssertTrue(mock.requests.allSatisfy { $0.identifier.hasPrefix("\(group.id)-") })
    }

    func testBothCitiesWeekdayReminderSchedulesOnlyCommonWeekdays() async throws {
        let mock = MockNotificationCenter()
        let cityID = insertCity(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "America/Los_Angeles"
        )
        let fixedNow = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 23,
            hour: 10,
            minute: 0
        )
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            now: { fixedNow },
            localWorkdays: { .mondayToFriday }
        )

        let group = try await service.addReminder(
            cityID: cityID,
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .bothCities,
            targetTimezoneId: "America/Los_Angeles",
            targetHour: 18,
            targetMinute: 0
        )

        XCTAssertEqual(
            mock.requests.map(\.identifier),
            [3, 4, 5, 6].map { "\(group.id)-\($0)" }
        )
    }

    func testDisjointBothCityWorkweeksReportNoCommonWorkday() async throws {
        let mock = MockNotificationCenter()
        let cityID = UUID()
        let city = CityModel(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "Asia/Shanghai",
            workdayMaskRaw: Workweek.tuesday.rawValue
        )
        city.id = cityID
        context.insert(city)
        try context.save()

        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            localWorkdays: { .monday }
        )

        do {
            _ = try await service.addReminder(
                cityID: cityID,
                cityName: "北京",
                timezoneId: "Asia/Shanghai",
                hour: 9,
                minute: 0,
                weekdayPolicy: .bothCities,
                targetTimezoneId: "Asia/Shanghai",
                targetHour: 9,
                targetMinute: 0
            )
            XCTFail("Expected noCommonWorkday")
        } catch {
            XCTAssertEqual(error as? CityReminderError, .noCommonWorkday)
        }

        XCTAssertTrue(try context.fetch(FetchDescriptor<ReminderModel>()).isEmpty)
        XCTAssertTrue(mock.requests.isEmpty)
    }

    func testWorkweekChangeToDisjointDaysKeepsReminderAndClearsSchedule() async throws {
        let mock = MockNotificationCenter()
        let cityID = UUID()
        let city = CityModel(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "Asia/Shanghai",
            workdayMaskRaw: Workweek.mondayToFriday.rawValue
        )
        city.id = cityID
        context.insert(city)
        try context.save()

        var localWorkdays = Workweek.mondayToFriday
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            localWorkdays: { localWorkdays }
        )
        let group = try await service.addReminder(
            cityID: cityID,
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .bothCities,
            targetTimezoneId: "Asia/Shanghai",
            targetHour: 9,
            targetMinute: 0
        )
        XCTAssertFalse(mock.requests.isEmpty)

        localWorkdays = .monday
        city.updateWorkdays(.tuesday)
        try context.save()
        let report = await service.rescheduleRemindersForWorkdayChanges(
            localWorkdayChanged: true,
            targetCityID: cityID
        )

        XCTAssertEqual(report.noCommonWorkdayCount, 1)
        XCTAssertTrue(report.failures.isEmpty)
        XCTAssertTrue(mock.requests.isEmpty)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ReminderModel>()).count, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ReminderModel>()).first?.id.uuidString, group.id)
    }

    func testCurrentCityWeekdayReminderSchedulesLocalWorkdays() async throws {
        let mock = MockNotificationCenter()
        let fixedNow = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 23,
            hour: 10,
            minute: 0
        )
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            now: { fixedNow },
            localWorkdays: { .mondayToFriday }
        )

        let group = try await service.addReminder(
            cityID: UUID(),
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .currentCity,
            targetTimezoneId: "America/Los_Angeles",
            targetHour: 18,
            targetMinute: 0
        )

        XCTAssertEqual(
            mock.requests.map(\.identifier),
            [2, 3, 4, 5, 6].map { "\(group.id)-\($0)" }
        )
    }

    func testTargetCityWeekdayReminderSchedulesDaysThatAreWorkdaysThere() async throws {
        let mock = MockNotificationCenter()
        let cityID = insertCity(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "America/Los_Angeles"
        )
        let fixedNow = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 23,
            hour: 10,
            minute: 0
        )
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            now: { fixedNow },
            localWorkdays: { .mondayToFriday }
        )

        let group = try await service.addReminder(
            cityID: cityID,
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .targetCity,
            targetTimezoneId: "America/Los_Angeles",
            targetHour: 18,
            targetMinute: 0
        )

        XCTAssertEqual(
            mock.requests.map(\.identifier),
            [3, 4, 5, 6, 7].map { "\(group.id)-\($0)" }
        )
    }

    func testRescheduleAfterTargetWorkweekChangeRebuildsAffectedReminder() async throws {
        let mock = MockNotificationCenter()
        let fixedNow = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 22,
            hour: 10,
            minute: 0
        )
        let cityID = UUID()
        let city = CityModel(
            cityName: "迪拜",
            cityEn: "Dubai",
            timezoneId: "Asia/Shanghai",
            sortIndex: 0,
            workdayMaskRaw: Workweek.mondayToFriday.rawValue
        )
        city.id = cityID
        context.insert(city)
        try context.save()

        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            now: { fixedNow },
            localWorkdays: { .mondayToFriday }
        )
        let group = try await service.addReminder(
            cityID: cityID,
            cityName: "迪拜",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .bothCities,
            targetTimezoneId: "Asia/Shanghai",
            targetHour: 10,
            targetMinute: 0
        )
        XCTAssertEqual(
            mock.requests.map(\.identifier),
            [2, 3, 4, 5, 6].map { "\(group.id)-\($0)" }
        )

        city.updateWorkdays(.sundayToThursday)
        try context.save()
        let report = await service.rescheduleRemindersForWorkdayChanges(targetCityID: cityID)

        XCTAssertEqual(report.scheduledCount, 1)
        XCTAssertEqual(
            mock.requests.map(\.identifier),
            [2, 3, 4, 5].map { "\(group.id)-\($0)" }
        )
        XCTAssertEqual(Set(mock.requests.map(\.identifier)).count, mock.requests.count)
    }

    func testRescheduleAfterLocalWorkweekChangeRebuildsCurrentCityReminder() async throws {
        let mock = MockNotificationCenter()
        let fixedNow = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 22,
            hour: 10,
            minute: 0
        )
        var localWorkdays = Workweek.mondayToFriday
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            now: { fixedNow },
            localWorkdays: { localWorkdays }
        )
        let group = try await service.addReminder(
            cityID: UUID(),
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .currentCity,
            targetTimezoneId: "America/Los_Angeles",
            targetHour: 18,
            targetMinute: 0
        )
        XCTAssertEqual(
            mock.requests.map(\.identifier),
            [2, 3, 4, 5, 6].map { "\(group.id)-\($0)" }
        )

        localWorkdays = .mondayToSaturday
        let report = await service.rescheduleRemindersForWorkdayChanges(
            localWorkdayChanged: true
        )

        XCTAssertEqual(report.scheduledCount, 1)
        XCTAssertEqual(
            mock.requests.map(\.identifier),
            [2, 3, 4, 5, 6, 7].map { "\(group.id)-\($0)" }
        )
        XCTAssertEqual(Set(mock.requests.map(\.identifier)).count, mock.requests.count)
    }

    func testRemoveReminderDeletesModelAndNotifications() async throws {
        let mock = MockNotificationCenter()
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)
        let group = try await service.addReminder(
            cityID: UUID(),
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 10,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Europe/London",
            targetHour: 3,
            targetMinute: 0
        )

        try await service.removeReminder(id: group.id)

        XCTAssertEqual(try context.fetch(FetchDescriptor<ReminderModel>()).count, 0)
        XCTAssertEqual(mock.requests.count, 0)
        XCTAssertTrue(mock.removedPendingIdentifiers.last?.contains("\(group.id)-daily") == true)
        XCTAssertTrue(mock.removedPendingIdentifiers.last?.contains("\(group.id)-3") == true)
    }

    func testRemoveReminderAlsoClearsAlreadyDeliveredNotification() async throws {
        let mock = MockNotificationCenter()
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)
        let group = try await service.addReminder(
            cityID: UUID(),
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 10,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Europe/London",
            targetHour: 3,
            targetMinute: 0
        )

        // 已送达的通知不再出现在 pending 列表中，删除提醒时仍应清理通知中心里的记录。
        mock.requests = []
        try await service.removeReminder(id: group.id)

        XCTAssertTrue(mock.removedDeliveredIdentifiers.last?.contains("\(group.id)-daily") == true)
        XCTAssertTrue(mock.removedDeliveredIdentifiers.last?.contains("\(group.id)-3") == true)
    }

    func testSynchronizeImportsLegacyNotificationReminder() async throws {
        let cityID = UUID()
        let city = CityModel(cityName: "上海", cityEn: "Shanghai", timezoneId: "Asia/Shanghai", sortIndex: 0)
        city.id = cityID
        context.insert(city)
        try context.save()

        let legacyGroup = CityReminderGroup(
            id: UUID().uuidString,
            cityID: cityID,
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 0
        )
        let mock = MockNotificationCenter()
        mock.requests = [legacyNotificationRequest(for: legacyGroup)]
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)

        await service.synchronize()

        let models = try context.fetch(FetchDescriptor<ReminderModel>())
        XCTAssertEqual(models.count, 1)
        XCTAssertEqual(models.first?.toGroup(), legacyGroup)
        XCTAssertEqual(mock.requests.count, 1)
        XCTAssertNotNil(mock.requests.first?.content.userInfo["scheduleVersion"])
    }

    func testUpdateReminderPolicyPersistsAndReschedules() async throws {
        let cityID = insertCity(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "America/Los_Angeles"
        )
        let reminder = ReminderModel(
            cityID: cityID,
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "America/Los_Angeles",
            targetHour: 18,
            targetMinute: 0
        )
        context.insert(reminder)
        try context.save()

        let fixedNow = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 23,
            hour: 10,
            minute: 0
        )
        let mock = MockNotificationCenter()
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            now: { fixedNow },
            localWorkdays: { .mondayToFriday }
        )

        try await service.updateReminderPolicy(
            id: reminder.id.uuidString,
            weekdayPolicy: .bothCities
        )

        let models = try context.fetch(FetchDescriptor<ReminderModel>())
        XCTAssertEqual(models.first?.weekdayPolicy, .bothCities)
        XCTAssertEqual(models.first?.weekdaysOnly, true)
        XCTAssertEqual(
            mock.requests.map(\.identifier),
            [3, 4, 5, 6].map { "\(reminder.id.uuidString)-\($0)" }
        )
        XCTAssertEqual(
            mock.requests.first?.content.userInfo["weekdayPolicy"] as? String,
            CityReminderWeekdayPolicy.bothCities.rawValue
        )
    }

    func testUpdateReminderPolicyRemovesStaleDailyNotification() async throws {
        let cityID = insertCity(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "America/Los_Angeles"
        )
        let fixedNow = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 23,
            hour: 10,
            minute: 0
        )
        let mock = MockNotificationCenter()
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            now: { fixedNow },
            localWorkdays: { .mondayToFriday }
        )
        let reminder = try await service.addReminder(
            cityID: cityID,
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "America/Los_Angeles",
            targetHour: 18,
            targetMinute: 0
        )
        XCTAssertEqual(mock.requests.map(\.identifier), ["\(reminder.id)-daily"])

        try await service.updateReminderPolicy(
            id: reminder.id,
            weekdayPolicy: .bothCities
        )

        let identifiers = mock.requests.map(\.identifier)
        XCTAssertFalse(identifiers.contains("\(reminder.id)-daily"))
        XCTAssertEqual(
            Set(identifiers),
            Set([3, 4, 5, 6].map { "\(reminder.id)-\($0)" })
        )
    }

    func testAddReminderRollsBackNotificationWhenPersistenceFails() async throws {
        let mock = MockNotificationCenter()
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: nil
        )

        do {
            _ = try await service.addReminder(
                cityID: UUID(),
                cityName: "上海",
                timezoneId: "Asia/Shanghai",
                hour: 9,
                minute: 0,
                weekdayPolicy: .everyDay,
                targetTimezoneId: "Asia/Tokyo",
                targetHour: 10,
                targetMinute: 0
            )
            XCTFail("Expected persistence failure")
        } catch let error as CityReminderError {
            XCTAssertEqual(error, .persistenceFailed)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertTrue(mock.requests.isEmpty)
    }

    func testAddReminderRejectsExhaustedCityNotificationBudget() async throws {
        let mock = MockNotificationCenter()
        for index in 0..<48 {
            let content = UNMutableNotificationContent()
            content.userInfo = ["reminderID": "existing-\(index)"]
            mock.requests.append(
                UNNotificationRequest(
                    identifier: "existing-\(index)-daily",
                    content: content,
                    trigger: nil
                )
            )
        }
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container
        )

        do {
            _ = try await service.addReminder(
                cityID: UUID(),
                cityName: "上海",
                timezoneId: "Asia/Shanghai",
                hour: 9,
                minute: 0,
                weekdayPolicy: .everyDay,
                targetTimezoneId: "Asia/Tokyo",
                targetHour: 10,
                targetMinute: 0
            )
            XCTFail("Expected notification limit error")
        } catch let error as CityReminderError {
            XCTAssertEqual(error, .notificationLimitReached)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertEqual(mock.requests.count, 48)
    }

    func testPauseReminderPersistsStateAndCancelsPendingNotifications() async throws {
        let mock = MockNotificationCenter()
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)
        let group = try await service.addReminder(
            cityID: UUID(),
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 30,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 30
        )
        XCTAssertEqual(mock.requests.count, 1)

        try await service.setReminderPaused(id: group.id, isPaused: true)

        let models = try context.fetch(FetchDescriptor<ReminderModel>())
        XCTAssertEqual(models.first?.isPaused, true)
        XCTAssertEqual(models.first?.toGroup().isPaused, true)
        XCTAssertTrue(mock.requests.isEmpty)
    }

    func testResumeReminderPersistsStateAndRestoresNotification() async throws {
        let mock = MockNotificationCenter()
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)
        let group = try await service.addReminder(
            cityID: UUID(),
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 30,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 30
        )

        try await service.setReminderPaused(id: group.id, isPaused: true)
        try await service.setReminderPaused(id: group.id, isPaused: false)

        let models = try context.fetch(FetchDescriptor<ReminderModel>())
        XCTAssertEqual(models.first?.isPaused, false)
        XCTAssertEqual(mock.requests.map(\.identifier), ["\(group.id)-daily"])
    }

    func testUpdatePausedReminderPolicyDoesNotScheduleNotifications() async throws {
        let reminder = ReminderModel(
            cityID: UUID(),
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "America/Los_Angeles",
            targetHour: 18,
            targetMinute: 0,
            isPaused: true
        )
        context.insert(reminder)
        try context.save()

        let mock = MockNotificationCenter()
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)

        try await service.updateReminderPolicy(
            id: reminder.id.uuidString,
            weekdayPolicy: .bothCities
        )

        let models = try context.fetch(FetchDescriptor<ReminderModel>())
        XCTAssertEqual(models.first?.weekdayPolicy, .bothCities)
        XCTAssertEqual(models.first?.isPaused, true)
        XCTAssertTrue(mock.requests.isEmpty)
    }

    func testResumeFailureKeepsReminderPaused() async throws {
        struct NotificationError: Error {}

        let mock = MockNotificationCenter()
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)
        let group = try await service.addReminder(
            cityID: UUID(),
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 30,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 30
        )

        try await service.setReminderPaused(id: group.id, isPaused: true)
        mock.addError = NotificationError()

        do {
            try await service.setReminderPaused(id: group.id, isPaused: false)
            XCTFail("Expected scheduling to fail")
        } catch {
            XCTAssertTrue(error is NotificationError)
        }

        let models = try context.fetch(FetchDescriptor<ReminderModel>())
        XCTAssertEqual(models.first?.isPaused, true)
        XCTAssertTrue(mock.requests.isEmpty)
    }

    func testSynchronizeKeepsPausedReminderPausedAndRemovesStaleNotifications() async throws {
        let cityID = UUID()
        let city = CityModel(cityName: "北京", cityEn: "Beijing", timezoneId: "Asia/Shanghai", sortIndex: 0)
        city.id = cityID
        context.insert(city)

        let reminder = ReminderModel(
            cityID: cityID,
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 10,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Europe/London",
            targetHour: 3,
            targetMinute: 0,
            isPaused: true
        )
        context.insert(reminder)
        try context.save()

        let group = reminder.toGroup()
        let mock = MockNotificationCenter()
        mock.requests = [legacyNotificationRequest(for: group)]
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)

        await service.synchronize()

        let models = try context.fetch(FetchDescriptor<ReminderModel>())
        XCTAssertEqual(models.count, 1)
        XCTAssertEqual(models.first?.isPaused, true)
        XCTAssertTrue(mock.requests.isEmpty)
    }

    func testSynchronizeReschedulesMissingNotification() async throws {
        let cityID = UUID()
        let city = CityModel(cityName: "北京", cityEn: "Beijing", timezoneId: "Asia/Shanghai", sortIndex: 0)
        city.id = cityID
        context.insert(city)

        let reminder = ReminderModel(
            cityID: cityID,
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 10,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Europe/London",
            targetHour: 3,
            targetMinute: 0
        )
        context.insert(reminder)
        try context.save()

        let mock = MockNotificationCenter()
        let service = CityReminderService(notificationCenter: mock, modelContainer: container)

        await service.synchronize()

        XCTAssertEqual(try context.fetch(FetchDescriptor<ReminderModel>()).count, 1)
        XCTAssertEqual(mock.requests.map(\.identifier), ["\(reminder.id.uuidString)-daily"])
    }

    func testSynchronizeReplacesStaleWeekdayNotifications() async throws {
        let cityID = UUID()
        let city = CityModel(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "Asia/Shanghai",
            sortIndex: 0,
            workdayMaskRaw: Workweek.mondayToFriday.rawValue
        )
        city.id = cityID
        context.insert(city)
        try context.save()

        let group = CityReminderGroup(
            id: UUID().uuidString,
            cityID: cityID,
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .bothCities,
            targetTimezoneId: "America/Los_Angeles",
            targetHour: 18,
            targetMinute: 0
        )
        let baseRequest = legacyNotificationRequest(for: group)
        let mock = MockNotificationCenter()
        mock.requests = [2, 3, 4, 5, 6].map { weekday in
            UNNotificationRequest(
                identifier: "\(group.id)-\(weekday)",
                content: baseRequest.content,
                trigger: nil
            )
        }
        let fixedNow = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 23,
            hour: 10,
            minute: 0
        )
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            now: { fixedNow },
            localWorkdays: { .mondayToFriday }
        )

        await service.synchronize()

        XCTAssertEqual(
            mock.requests.map(\.identifier),
            [3, 4, 5, 6].map { "\(group.id)-\($0)" }
        )
    }

    func testNotificationDeliveryAvailabilityReflectsAuthorizationStatus() async {
        let mock = MockNotificationCenter()
        let service = CityReminderService(notificationCenter: mock)

        mock.authorizationStatus = .authorized
        var isAvailable = await service.isNotificationDeliveryAvailable()
        XCTAssertTrue(isAvailable)

        mock.authorizationStatus = .provisional
        isAvailable = await service.isNotificationDeliveryAvailable()
        XCTAssertTrue(isAvailable)

        mock.authorizationStatus = .ephemeral
        isAvailable = await service.isNotificationDeliveryAvailable()
        XCTAssertTrue(isAvailable)

        mock.authorizationStatus = .denied
        isAvailable = await service.isNotificationDeliveryAvailable()
        XCTAssertFalse(isAvailable)

        mock.authorizationStatus = .notDetermined
        isAvailable = await service.isNotificationDeliveryAvailable()
        XCTAssertFalse(isAvailable)
    }

    func testAddReminderUsesInjectedDefaultSound() async throws {
        let mock = MockNotificationCenter()
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            defaultSound: { .alarm },
            isProUnlocked: { true }
        )

        try await service.addReminder(
            cityID: UUID(),
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 0
        )

        let request = try XCTUnwrap(mock.requests.first)
        XCTAssertEqual(
            request.content.userInfo["reminderSoundID"] as? String,
            ReminderSound.alarm.rawValue
        )
        XCTAssertNotNil(request.content.userInfo["reminderSoundFingerprint"] as? String)
        XCTAssertEqual(
            request.content.userInfo["reminderSoundFingerprint"] as? String,
            BuiltInReminderSoundProvider().fingerprint(for: .alarm)
        )
        XCTAssertNotNil(request.content.sound)
    }

    func testDefaultSoundChangeReschedulesAllActiveReminders() async throws {
        let mock = MockNotificationCenter()
        let defaultSound = ReminderSoundBox()
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            defaultSound: { defaultSound.value },
            isProUnlocked: { true }
        )
        let inherited = try await service.addReminder(
            cityID: UUID(),
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 0
        )
        let second = try await service.addReminder(
            cityID: UUID(),
            cityName: "北京",
            timezoneId: "Asia/Shanghai",
            hour: 10,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Europe/London",
            targetHour: 3,
            targetMinute: 0
        )

        defaultSound.value = .alarm
        await service.rescheduleRemindersForSoundChange()

        let inheritedRequest = try XCTUnwrap(
            mock.requests.first { $0.identifier.hasPrefix("\(inherited.id)-") }
        )
        let secondRequest = try XCTUnwrap(
            mock.requests.first { $0.identifier.hasPrefix("\(second.id)-") }
        )
        XCTAssertEqual(
            inheritedRequest.content.userInfo["reminderSoundID"] as? String,
            ReminderSound.alarm.rawValue
        )
        XCTAssertEqual(
            secondRequest.content.userInfo["reminderSoundID"] as? String,
            ReminderSound.alarm.rawValue
        )
        XCTAssertEqual(mock.requests.count, 2)
        XCTAssertTrue(mock.requests.allSatisfy { request in
            request.content.userInfo["reminderSoundFingerprint"] as? String
                == BuiltInReminderSoundProvider().fingerprint(for: .alarm)
        })
    }

    func testServiceFallsBackFromProSoundWhenLocked() async throws {
        let mock = MockNotificationCenter()
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            defaultSound: { .alarm },
            isProUnlocked: { false }
        )

        try await service.addReminder(
            cityID: UUID(),
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 0
        )

        let request = try XCTUnwrap(mock.requests.first)
        XCTAssertEqual(
            request.content.userInfo["reminderSoundID"] as? String,
            ReminderSoundPreferences.fallbackSound.rawValue
        )
    }

    func testSoundRescheduleReportsFailures() async throws {
        let mock = MockNotificationCenter()
        let defaultSound = ReminderSoundBox()
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            defaultSound: { defaultSound.value },
            isProUnlocked: { true }
        )

        _ = try await service.addReminder(
            cityID: UUID(),
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 0
        )

        defaultSound.value = .alarm
        mock.addError = CocoaError(.fileWriteUnknown)
        let report = await service.rescheduleRemindersForSoundChange()

        XCTAssertTrue(report.hasFailures)
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertEqual(report.scheduledCount, 0)
        XCTAssertEqual(mock.requests.count, 1)
        XCTAssertEqual(
            mock.requests.first?.content.userInfo["reminderSoundID"] as? String,
            ReminderSound.system.rawValue
        )
    }

    func testPausedReminderIsNotRescheduledForGlobalSoundChange() async throws {
        let mock = MockNotificationCenter()
        let defaultSound = ReminderSoundBox()
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            defaultSound: { defaultSound.value }
        )
        let group = try await service.addReminder(
            cityID: UUID(),
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 0
        )
        try await service.setReminderPaused(id: group.id, isPaused: true)

        defaultSound.value = .alarm
        await service.rescheduleRemindersForSoundChange()

        let model = try XCTUnwrap(try context.fetch(FetchDescriptor<ReminderModel>()).first)
        XCTAssertEqual(model.isPaused, true)
        XCTAssertTrue(mock.requests.isEmpty)
    }

    func testSynchronizeRefreshesSoundWhenDefaultChanges() async throws {
        let cityID = UUID()
        let city = CityModel(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            sortIndex: 0
        )
        city.id = cityID
        context.insert(city)

        let mock = MockNotificationCenter()
        let defaultSound = ReminderSoundBox()
        let firstService = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            defaultSound: { defaultSound.value }
        )
        _ = try await firstService.addReminder(
            cityID: cityID,
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 0
        )

        defaultSound.value = .gentleMarimba
        let secondService = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            defaultSound: { defaultSound.value }
        )
        await secondService.synchronize()

        XCTAssertEqual(
            mock.requests.first?.content.userInfo["reminderSoundID"] as? String,
            ReminderSound.gentleMarimba.rawValue
        )
    }

    func testSynchronizeRefreshesNotificationWithStaleScheduleVersion() async throws {
        let cityID = UUID()
        let city = CityModel(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            sortIndex: 0
        )
        city.id = cityID
        context.insert(city)
        try context.save()

        let mock = MockNotificationCenter()
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container,
            defaultSound: { .alarm },
            isProUnlocked: { true }
        )
        _ = try await service.addReminder(
            cityID: cityID,
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 0
        )

        let scheduledRequest = try XCTUnwrap(mock.requests.first)
        let staleContent = try XCTUnwrap(
            scheduledRequest.content.mutableCopy() as? UNMutableNotificationContent
        )
        staleContent.userInfo["scheduleVersion"] = 1
        mock.requests = [
            UNNotificationRequest(
                identifier: scheduledRequest.identifier,
                content: staleContent,
                trigger: scheduledRequest.trigger
            )
        ]

        await service.synchronize()

        let refreshedRequest = try XCTUnwrap(mock.requests.first)
        XCTAssertNotEqual(
            refreshedRequest.content.userInfo["scheduleVersion"] as? Int,
            1
        )
        XCTAssertEqual(
            refreshedRequest.content.userInfo["reminderSoundFingerprint"] as? String,
            BuiltInReminderSoundProvider().fingerprint(for: .alarm)
        )
        XCTAssertNotNil(refreshedRequest.content.sound)
    }

    func testRescheduleAfterCustomNameChangeUpdatesNotificationTitle() async throws {
        let mock = MockNotificationCenter()
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container
        )
        let cityID = insertCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai"
        )
        _ = try await service.addReminder(
            cityID: cityID,
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 0
        )

        let city = try XCTUnwrap(
            try context.fetch(FetchDescriptor<CityModel>())
                .first(where: { $0.id == cityID })
        )
        city.customName = "妈妈"
        try context.save()
        await service.rescheduleReminders(
            for: cityID,
            notificationTitle: "妈妈"
        )

        XCTAssertEqual(mock.requests.first?.content.title, "妈妈")

        city.customName = nil
        try context.save()
        let realCityTitle = CityDisplay.primaryName(
            cityName: city.cityName,
            cityEn: city.cityEn
        )
        await service.rescheduleReminders(
            for: cityID,
            notificationTitle: realCityTitle
        )

        XCTAssertEqual(mock.requests.first?.content.title, realCityTitle)
    }

    func testSynchronizeRefreshesNotificationAfterCustomNameChange() async throws {
        let cityID = insertCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            customName: "妈妈"
        )
        let mock = MockNotificationCenter()
        let service = CityReminderService(
            notificationCenter: mock,
            modelContainer: container
        )
        _ = try await service.addReminder(
            cityID: cityID,
            cityName: "上海",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            weekdayPolicy: .everyDay,
            targetTimezoneId: "Asia/Tokyo",
            targetHour: 10,
            targetMinute: 0
        )

        let scheduledRequest = try XCTUnwrap(mock.requests.first)
        let staleContent = try XCTUnwrap(
            scheduledRequest.content.mutableCopy() as? UNMutableNotificationContent
        )
        staleContent.title = "旧标题"
        mock.requests = [
            UNNotificationRequest(
                identifier: scheduledRequest.identifier,
                content: staleContent,
                trigger: scheduledRequest.trigger
            )
        ]

        await service.synchronize()

        XCTAssertEqual(mock.requests.first?.content.title, "妈妈")
    }

    @discardableResult
    private func insertCity(
        cityName: String,
        cityEn: String,
        timezoneId: String,
        customName: String? = nil,
        workdays: Workweek = .mondayToFriday
    ) -> UUID {
        let city = CityModel(
            cityName: cityName,
            cityEn: cityEn,
            customName: customName,
            timezoneId: timezoneId,
            workdayMaskRaw: workdays.rawValue
        )
        context.insert(city)
        try? context.save()
        return city.id
    }

    private func legacyNotificationRequest(for group: CityReminderGroup) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = group.cityName
        content.userInfo = [
            "reminderID": group.id,
            "cityID": group.cityID.uuidString,
            "cityName": group.cityName,
            "timezoneId": group.timezoneId,
            "hour": group.hour,
            "minute": group.minute,
            "weekdaysOnly": group.weekdayPolicy.legacyWeekdaysOnly,
            "targetTimezoneId": group.targetTimezoneId,
            "targetHour": group.targetHour,
            "targetMinute": group.targetMinute
        ]
        return UNNotificationRequest(identifier: "\(group.id)-daily", content: content, trigger: nil)
    }

    private func date(
        timezoneId: String,
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int
    ) throws -> Date {
        let timezone = try XCTUnwrap(TimeZone(identifier: timezoneId))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        return try XCTUnwrap(
            calendar.date(
                from: DateComponents(
                    year: year,
                    month: month,
                    day: day,
                    hour: hour,
                    minute: minute
                )
            )
        )
    }
}
