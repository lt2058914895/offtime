import SwiftData
import XCTest
@testable import offtime

@MainActor
final class StoreMigrationTests: XCTestCase {
    private var rootURL: URL!
    private var storeURL: URL!

    private let cityID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
    private let meetingID = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
    private let reminderID = UUID(uuidString: "10000000-0000-0000-0000-000000000003")!

    override func setUpWithError() throws {
        rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("offtime-migration-tests-\(UUID().uuidString)", isDirectory: true)
        storeURL = rootURL.appendingPathComponent("default.store")
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: rootURL)
        rootURL = nil
        storeURL = nil
    }

    func testLegacyV1StoreMigratesToV2AndPreservesUserData() throws {
        try createLegacyStore()
        try migrateAndVerifyStore()
        try reopenMigratedStoreAndVerifyPersistence()
    }

    private func createLegacyStore() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV1.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext

        let city = AppStoreSchemaV1.CityModel(
            id: cityID,
            cityName: "纽约",
            cityEn: "New York",
            timezoneId: "America/New_York",
            country: "US",
            sortIndex: 0,
            workStartHour: 8,
            workEndHour: 17,
            localWorkStart: 10,
            localWorkEnd: 19
        )
        let meeting = AppStoreSchemaV1.MeetingModel(
            id: meetingID,
            startDate: legacyDate,
            durationMinutes: 45,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海", "纽约"],
            participantEnNames: ["Shanghai", "New York"],
            participantTimezoneIds: ["Asia/Shanghai", "America/New_York"],
            createdAt: legacyDate.addingTimeInterval(60),
            title: "旧版本会议",
            notes: "应完整保留",
            reminderLeadTimeMinutes: 15
        )
        let reminder = AppStoreSchemaV1.ReminderModel(
            id: reminderID,
            cityID: cityID,
            cityName: "纽约",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 30,
            weekdaysOnly: true,
            weekdayPolicyRaw: CityReminderWeekdayPolicy.bothCities.rawValue,
            targetTimezoneId: "America/New_York",
            targetHour: 20,
            targetMinute: 30,
            createdAt: legacyDate.addingTimeInterval(120)
        )

        context.insert(city)
        context.insert(meeting)
        context.insert(reminder)
        try context.save()
    }

    private func migrateAndVerifyStore() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV2.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AppStoreMigrationPlan.self,
            configurations: [configuration]
        )
        let context = container.mainContext

        let cities = try context.fetch(FetchDescriptor<CityModel>())
        let city = try XCTUnwrap(cities.first)
        XCTAssertEqual(city.id, cityID)
        XCTAssertEqual(city.cityName, "纽约")
        XCTAssertEqual(city.country, "US")
        XCTAssertEqual(city.workHours, WorkHours(startMinutes: 8 * 60, endMinutes: 17 * 60))
        XCTAssertEqual(city.localWorkHours, WorkHours(startMinutes: 10 * 60, endMinutes: 19 * 60))
        XCTAssertNil(city.workdayMaskRaw)
        XCTAssertEqual(city.workdays, .everyDay)

        XCTAssertTrue(city.migrateLegacyWorkHoursIfNeeded())
        XCTAssertTrue(city.migrateLegacyWorkdaysIfNeeded())
        XCTAssertEqual(city.workStartMinutes, 8 * 60)
        XCTAssertEqual(city.localWorkEndMinutes, 19 * 60)
        XCTAssertEqual(city.workdayMaskRaw, Workweek.everyDay.rawValue)

        let meetings = try context.fetch(FetchDescriptor<MeetingModel>())
        let meeting = try XCTUnwrap(meetings.first)
        XCTAssertEqual(meeting.id, meetingID)
        XCTAssertEqual(meeting.durationMinutes, 45)
        XCTAssertEqual(meeting.participantNames, ["上海", "纽约"])
        XCTAssertEqual(meeting.participantEnNames, ["Shanghai", "New York"])
        XCTAssertEqual(meeting.title, "旧版本会议")
        XCTAssertEqual(meeting.notes, "应完整保留")

        let reminders = try context.fetch(FetchDescriptor<ReminderModel>())
        let reminder = try XCTUnwrap(reminders.first)
        XCTAssertEqual(reminder.id, reminderID)
        XCTAssertEqual(reminder.hour, 9)
        XCTAssertEqual(reminder.minute, 30)
        XCTAssertEqual(reminder.weekdayPolicy, .bothCities)

        try context.save()
    }

    private func reopenMigratedStoreAndVerifyPersistence() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV2.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AppStoreMigrationPlan.self,
            configurations: [configuration]
        )
        let context = container.mainContext

        let cities = try context.fetch(FetchDescriptor<CityModel>())
        let city = try XCTUnwrap(cities.first)
        XCTAssertEqual(city.workdayMaskRaw, Workweek.everyDay.rawValue)
        XCTAssertEqual(city.workStartMinutes, 8 * 60)
        XCTAssertEqual(city.localWorkEndMinutes, 19 * 60)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MeetingModel>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ReminderModel>()), 1)
    }

    private var legacyDate: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar.date(
            from: DateComponents(year: 2026, month: 11, day: 18, hour: 10, minute: 0)
        )!
    }
}
