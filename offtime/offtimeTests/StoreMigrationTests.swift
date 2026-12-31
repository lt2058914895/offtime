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
    private let participantGroupID =
        UUID(uuidString: "10000000-0000-0000-0000-000000000004")!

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

    func testLegacyV1StoreMigratesToV7AndPreservesUserData() throws {
        try createLegacyStore()
        try migrateAndVerifyStore()
        try reopenMigratedStoreAndVerifyPersistence()
    }

    func testV2StoreMigratesToV7AndSupportsRecurringMeetings() throws {
        try createV2Store()
        try migrateV2StoreAndPersistRecurrence()
        try reopenV7StoreAndVerifyRecurrence()
    }

    func testV3StoreMigratesToV7AndPreservesRecurringMeetings() throws {
        try createV3Store()
        try migrateV3StoreAndVerifyDefaults()
    }

    func testV4StoreMigratesToV7AndPersistsParticipantGroups() throws {
        try createV4Store()
        try migrateV4StoreAndPersistParticipantGroup()
        try reopenV7StoreAndVerifyParticipantGroup()
    }

    func testV5StoreMigratesToV7AndPreservesData() throws {
        try createV5Store()
        try migrateV5StoreAndVerifyDefaults()
    }

    func testV6StoreMigratesToV7AndPreservesData() throws {
        try createV6Store()
        try migrateV6StoreAndVerifyDefaults()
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
        let schema = Schema(versionedSchema: AppStoreSchemaV7.self)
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
        XCTAssertNil(city.customName)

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
        XCTAssertNil(meeting.recurrence)
        XCTAssertNil(meeting.participantCustomNames)
        XCTAssertNil(meeting.participantLocalFlags)

        let reminders = try context.fetch(FetchDescriptor<ReminderModel>())
        let reminder = try XCTUnwrap(reminders.first)
        XCTAssertEqual(reminder.id, reminderID)
        XCTAssertEqual(reminder.hour, 9)
        XCTAssertEqual(reminder.minute, 30)
        XCTAssertEqual(reminder.weekdayPolicy, .bothCities)
        XCTAssertEqual(
            try context.fetchCount(
                FetchDescriptor<MeetingParticipantGroupModel>()
            ),
            0
        )

        try context.save()
    }

    private func reopenMigratedStoreAndVerifyPersistence() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV7.self)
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
        XCTAssertEqual(
            try context.fetchCount(
                FetchDescriptor<MeetingParticipantGroupModel>()
            ),
            0
        )
    }

    private func createV2Store() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV2.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let meeting = AppStoreSchemaV2.MeetingModel(
            id: meetingID,
            startDate: legacyDate,
            durationMinutes: 45,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海", "伦敦"],
            participantEnNames: ["Shanghai", "London"],
            participantTimezoneIds: ["Asia/Shanghai", "Europe/London"],
            title: "2.0 会议",
            reminderLeadTimeMinutes: 10,
            scheduleSourceRaw: MeetingScheduleSource.inAppReminder.rawValue
        )
        context.insert(meeting)
        try context.save()
    }

    private func migrateV2StoreAndPersistRecurrence() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV7.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AppStoreMigrationPlan.self,
            configurations: [configuration]
        )
        let context = container.mainContext
        let meeting = try XCTUnwrap(
            try context.fetch(FetchDescriptor<MeetingModel>()).first
        )

        XCTAssertEqual(meeting.id, meetingID)
        XCTAssertEqual(meeting.title, "2.0 会议")
        XCTAssertNil(meeting.recurrence)
        XCTAssertNil(meeting.participantCustomNames)
        XCTAssertNil(meeting.participantLocalFlags)
        XCTAssertEqual(
            try context.fetchCount(
                FetchDescriptor<MeetingParticipantGroupModel>()
            ),
            0
        )

        meeting.recurrence = MeetingRecurrence(
            frequency: .biweekly,
            anchorTimezoneId: "Europe/London",
            endDate: legacyDate.addingTimeInterval(30 * 24 * 60 * 60)
        )
        try context.save()
    }

    private func reopenV7StoreAndVerifyRecurrence() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV7.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AppStoreMigrationPlan.self,
            configurations: [configuration]
        )
        let context = container.mainContext
        let meeting = try XCTUnwrap(
            try context.fetch(FetchDescriptor<MeetingModel>()).first
        )

        XCTAssertEqual(meeting.recurrence?.frequency, .biweekly)
        XCTAssertEqual(meeting.recurrence?.anchorTimezoneId, "Europe/London")
        XCTAssertEqual(
            meeting.recurrence?.endDate,
            legacyDate.addingTimeInterval(30 * 24 * 60 * 60)
        )
        XCTAssertNil(meeting.participantCustomNames)
    }

    private func createV3Store() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV3.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext

        let city = AppStoreSchemaV3.CityModel(
            id: cityID,
            cityName: "伦敦",
            cityEn: "London",
            timezoneId: "Europe/London",
            country: "GB",
            sortIndex: 0,
            workStartMinutes: 9 * 60,
            workEndMinutes: 18 * 60,
            localWorkStartMinutes: 8 * 60,
            localWorkEndMinutes: 22 * 60,
            workdayMaskRaw: Workweek.mondayToFriday.rawValue
        )
        let meeting = AppStoreSchemaV3.MeetingModel(
            id: meetingID,
            startDate: legacyDate,
            durationMinutes: 45,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海", "伦敦"],
            participantEnNames: ["Shanghai", "London"],
            participantTimezoneIds: ["Asia/Shanghai", "Europe/London"],
            title: "3.0 周期会议",
            notes: "迁移后保留",
            reminderLeadTimeMinutes: 10,
            scheduleSourceRaw: MeetingScheduleSource.inAppReminder.rawValue,
            recurrenceFrequencyRaw: MeetingRecurrenceFrequency.weekly.rawValue,
            recurrenceAnchorTimezoneId: "Europe/London",
            recurrenceEndDate: legacyDate.addingTimeInterval(14 * 24 * 60 * 60)
        )
        let reminder = AppStoreSchemaV3.ReminderModel(
            id: reminderID,
            cityID: cityID,
            cityName: "伦敦",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 30,
            weekdaysOnly: true,
            weekdayPolicyRaw: CityReminderWeekdayPolicy.bothCities.rawValue,
            targetTimezoneId: "Europe/London",
            targetHour: 20,
            targetMinute: 30,
            createdAt: legacyDate.addingTimeInterval(120)
        )

        context.insert(city)
        context.insert(meeting)
        context.insert(reminder)
        try context.save()
    }

    private func migrateV3StoreAndVerifyDefaults() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV7.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AppStoreMigrationPlan.self,
            configurations: [configuration]
        )
        let context = container.mainContext

        let city = try XCTUnwrap(try context.fetch(FetchDescriptor<CityModel>()).first)
        XCTAssertEqual(city.id, cityID)
        XCTAssertEqual(city.cityName, "伦敦")
        XCTAssertEqual(city.workHours, WorkHours(startMinutes: 9 * 60, endMinutes: 18 * 60))
        XCTAssertEqual(city.localWorkHours, WorkHours(startMinutes: 8 * 60, endMinutes: 22 * 60))
        XCTAssertEqual(city.workdays, .mondayToFriday)
        XCTAssertNil(city.customName)

        let meeting = try XCTUnwrap(try context.fetch(FetchDescriptor<MeetingModel>()).first)
        XCTAssertEqual(meeting.id, meetingID)
        XCTAssertEqual(meeting.title, "3.0 周期会议")
        XCTAssertEqual(meeting.notes, "迁移后保留")
        XCTAssertEqual(meeting.participantTimezoneIds, ["Asia/Shanghai", "Europe/London"])
        XCTAssertNil(meeting.participantCustomNames)
        XCTAssertNil(meeting.participantLocalFlags)
        XCTAssertEqual(meeting.recurrence?.frequency, .weekly)
        XCTAssertEqual(meeting.recurrence?.anchorTimezoneId, "Europe/London")
        XCTAssertEqual(
            meeting.recurrence?.endDate,
            legacyDate.addingTimeInterval(14 * 24 * 60 * 60)
        )

        let reminder = try XCTUnwrap(try context.fetch(FetchDescriptor<ReminderModel>()).first)
        XCTAssertEqual(reminder.id, reminderID)
        XCTAssertEqual(reminder.cityID, cityID)
        XCTAssertEqual(reminder.weekdayPolicy, .bothCities)
        XCTAssertEqual(reminder.targetTimezoneId, "Europe/London")
        XCTAssertEqual(
            try context.fetchCount(
                FetchDescriptor<MeetingParticipantGroupModel>()
            ),
            0
        )
    }

    private func createV4Store() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV4.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext

        let city = AppStoreSchemaV4.CityModel(
            id: cityID,
            cityName: "伦敦",
            cityEn: "London",
            customName: "伦敦办公室",
            timezoneId: "Europe/London",
            country: "GB",
            sortIndex: 0,
            workStartMinutes: 9 * 60,
            workEndMinutes: 18 * 60,
            localWorkStartMinutes: 8 * 60,
            localWorkEndMinutes: 22 * 60,
            workdayMaskRaw: Workweek.mondayToFriday.rawValue
        )
        let meeting = AppStoreSchemaV4.MeetingModel(
            id: meetingID,
            startDate: legacyDate,
            durationMinutes: 45,
            localTimezoneId: "Asia/Shanghai",
            participantNames: ["上海", "伦敦"],
            participantEnNames: ["Shanghai", "London"],
            participantTimezoneIds: ["Asia/Shanghai", "Europe/London"],
            participantCustomNames: ["上海办公室", "伦敦办公室"],
            participantLocalFlags: [true, false],
            createdAt: legacyDate.addingTimeInterval(60),
            title: "4.0 周期会议",
            notes: "迁移后完整保留",
            reminderLeadTimeMinutes: 10,
            scheduleSourceRaw: MeetingScheduleSource.systemCalendar.rawValue,
            recurrenceFrequencyRaw: MeetingRecurrenceFrequency.biweekly.rawValue,
            recurrenceAnchorTimezoneId: "Europe/London",
            recurrenceEndDate: legacyDate.addingTimeInterval(30 * 24 * 60 * 60)
        )
        let reminder = AppStoreSchemaV4.ReminderModel(
            id: reminderID,
            cityID: cityID,
            cityName: "伦敦",
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 30,
            weekdaysOnly: true,
            weekdayPolicyRaw: CityReminderWeekdayPolicy.currentCity.rawValue,
            targetTimezoneId: "Europe/London",
            targetHour: 20,
            targetMinute: 30,
            triggerCityName: "上海",
            triggerCityEn: "Shanghai",
            createdAt: legacyDate.addingTimeInterval(120)
        )

        context.insert(city)
        context.insert(meeting)
        context.insert(reminder)
        try context.save()
    }

    private func migrateV4StoreAndPersistParticipantGroup() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV7.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AppStoreMigrationPlan.self,
            configurations: [configuration]
        )
        let context = container.mainContext

        let city = try XCTUnwrap(try context.fetch(FetchDescriptor<CityModel>()).first)
        XCTAssertEqual(city.id, cityID)
        XCTAssertEqual(city.cityName, "伦敦")
        XCTAssertEqual(city.customName, "伦敦办公室")
        XCTAssertEqual(city.workHours, WorkHours(startMinutes: 9 * 60, endMinutes: 18 * 60))
        XCTAssertEqual(city.localWorkHours, WorkHours(startMinutes: 8 * 60, endMinutes: 22 * 60))
        XCTAssertEqual(city.workdays, .mondayToFriday)

        let meeting = try XCTUnwrap(try context.fetch(FetchDescriptor<MeetingModel>()).first)
        XCTAssertEqual(meeting.id, meetingID)
        XCTAssertEqual(meeting.title, "4.0 周期会议")
        XCTAssertEqual(meeting.notes, "迁移后完整保留")
        XCTAssertEqual(meeting.participantCustomNames, ["上海办公室", "伦敦办公室"])
        XCTAssertEqual(meeting.participantLocalFlags, [true, false])
        XCTAssertEqual(meeting.scheduleSource, .systemCalendar)
        XCTAssertEqual(meeting.recurrence?.frequency, .biweekly)
        XCTAssertEqual(meeting.recurrence?.anchorTimezoneId, "Europe/London")
        XCTAssertEqual(
            meeting.recurrence?.endDate,
            legacyDate.addingTimeInterval(30 * 24 * 60 * 60)
        )

        let reminder = try XCTUnwrap(try context.fetch(FetchDescriptor<ReminderModel>()).first)
        XCTAssertEqual(reminder.id, reminderID)
        XCTAssertEqual(reminder.weekdayPolicy, .currentCity)
        XCTAssertEqual(reminder.triggerCityName, "上海")
        XCTAssertEqual(reminder.triggerCityEn, "Shanghai")
        XCTAssertEqual(
            try context.fetchCount(
                FetchDescriptor<MeetingParticipantGroupModel>()
            ),
            0
        )

        context.insert(
            MeetingParticipantGroupModel(
                id: participantGroupID,
                name: "伦敦项目组",
                memberIDs: ["local", cityID.uuidString],
                sortIndex: 2,
                createdAt: legacyDate,
                updatedAt: legacyDate.addingTimeInterval(60)
            )
        )
        try context.save()
    }

    private func reopenV7StoreAndVerifyParticipantGroup() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV7.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AppStoreMigrationPlan.self,
            configurations: [configuration]
        )
        let context = container.mainContext
        let group = try XCTUnwrap(
            try context.fetch(
                FetchDescriptor<MeetingParticipantGroupModel>()
            ).first
        )

        XCTAssertEqual(group.id, participantGroupID)
        XCTAssertEqual(group.name, "伦敦项目组")
        XCTAssertEqual(group.memberIDs, ["local", cityID.uuidString])
        XCTAssertEqual(group.sortIndex, 2)
        XCTAssertEqual(group.createdAt, legacyDate)
        XCTAssertEqual(group.updatedAt, legacyDate.addingTimeInterval(60))
    }

    private func createV5Store() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV5.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(
            for: schema,
            configurations: [configuration]
        )
        let context = container.mainContext
        context.insert(
            AppStoreSchemaV5.CityModel(
                id: cityID,
                cityName: "巴黎",
                cityEn: "Paris",
                customName: "巴黎办公室",
                timezoneId: "Europe/Paris",
                country: "FR",
                sortIndex: 1,
                workStartMinutes: 9 * 60,
                workEndMinutes: 18 * 60,
                localWorkStartMinutes: 8 * 60,
                localWorkEndMinutes: 22 * 60,
                workdayMaskRaw: Workweek.mondayToFriday.rawValue
            )
        )
        context.insert(
            AppStoreSchemaV5.MeetingParticipantGroupModel(
                id: participantGroupID,
                name: "巴黎项目组",
                memberIDs: ["local", cityID.uuidString],
                sortIndex: 1,
                createdAt: legacyDate,
                updatedAt: legacyDate
            )
        )
        try context.save()
    }

    private func migrateV5StoreAndVerifyDefaults() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV7.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AppStoreMigrationPlan.self,
            configurations: [configuration]
        )
        let context = container.mainContext
        let city = try XCTUnwrap(
            try context.fetch(FetchDescriptor<CityModel>()).first
        )
        XCTAssertEqual(city.id, cityID)
        XCTAssertEqual(city.cityName, "巴黎")
        XCTAssertEqual(city.customName, "巴黎办公室")

        let group = try XCTUnwrap(
            try context.fetch(
                FetchDescriptor<MeetingParticipantGroupModel>()
            ).first
        )
        XCTAssertEqual(group.id, participantGroupID)
        XCTAssertEqual(group.name, "巴黎项目组")
        XCTAssertEqual(group.memberIDs, ["local", cityID.uuidString])
    }

    private func createV6Store() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV6.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(
            for: schema,
            configurations: [configuration]
        )
        let context = container.mainContext
        context.insert(
            AppStoreSchemaV6.CityModel(
                id: cityID,
                cityName: "东京",
                cityEn: "Tokyo",
                customName: "东京办公室",
                timezoneId: "Asia/Tokyo",
                country: "JP",
                sortIndex: 0
            )
        )
        try context.save()
    }

    private func migrateV6StoreAndVerifyDefaults() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV7.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AppStoreMigrationPlan.self,
            configurations: [configuration]
        )
        let city = try XCTUnwrap(
            try container.mainContext.fetch(
                FetchDescriptor<CityModel>()
            ).first
        )
        XCTAssertEqual(city.id, cityID)
        XCTAssertEqual(city.cityName, "东京")
        XCTAssertEqual(city.customName, "东京办公室")
        XCTAssertGreaterThan(
            city.updatedAt.timeIntervalSince1970,
            legacyDate.timeIntervalSince1970
        )
    }

    private var legacyDate: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar.date(
            from: DateComponents(year: 2026, month: 11, day: 18, hour: 10, minute: 0)
        )!
    }
}
