import XCTest
import SwiftData
@testable import offtime

final class WorkdayIntegrationTests: XCTestCase {
    private let service = TimezoneService.shared

    func testCrossDateBoundaryUsesEachCityLocalWeekday() throws {
        let mondayMorningInShanghai = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 24,
            hour: 9
        )

        let overlap = service.getWorkingHoursOverlap(
            timezoneId: "America/New_York",
            date: mondayMorningInShanghai,
            localTimezoneId: "Asia/Shanghai",
            localWorkStartMinutes: 0,
            localWorkEndMinutes: MinuteTime.minutesPerDay,
            targetWorkStartMinutes: 0,
            targetWorkEndMinutes: MinuteTime.minutesPerDay,
            localWorkdays: .mondayToFriday,
            targetWorkdays: .mondayToFriday
        )

        // 上海周一 09:00 是纽约周日 21:00，不能因为发起地是周一就算共同工作日。
        XCTAssertFalse(overlap.isCurrentlyOverlapping)
        XCTAssertFalse(overlap.halfHourlyOverlap[18])
        // 上海周一 12:00 起纽约进入周一。
        XCTAssertTrue(overlap.halfHourlyOverlap[24])
    }

    func testMiddleEastWorkweekRemovesFridayAndFindsNextMonday() throws {
        let fridayInShanghai = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 21,
            hour: 13
        )

        let overlap = service.getWorkingHoursOverlap(
            timezoneId: "Asia/Dubai",
            date: fridayInShanghai,
            localTimezoneId: "Asia/Shanghai",
            localWorkStartMinutes: 9 * 60,
            localWorkEndMinutes: 18 * 60,
            targetWorkStartMinutes: 9 * 60,
            targetWorkEndMinutes: 18 * 60,
            localWorkdays: .mondayToFriday,
            targetWorkdays: .sundayToThursday
        )

        XCTAssertFalse(overlap.isCurrentlyOverlapping)
        XCTAssertFalse(overlap.halfHourlyOverlap.contains(true))
        XCTAssertEqual(
            overlap.nextOverlapDate,
            try date(
                timezoneId: "Asia/Shanghai",
                year: 2026,
                month: 8,
                day: 24,
                hour: 13
            )
        )
    }

    func testNextOverlapCanLandOnTheEighthNaturalDay() throws {
        let afterWorkOnThursday = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 9,
            day: 3,
            hour: 19
        )

        let overlap = service.getWorkingHoursOverlap(
            timezoneId: "Asia/Shanghai",
            date: afterWorkOnThursday,
            localTimezoneId: "Asia/Shanghai",
            localWorkStartMinutes: 9 * 60,
            localWorkEndMinutes: 18 * 60,
            targetWorkStartMinutes: 9 * 60,
            targetWorkEndMinutes: 18 * 60,
            localWorkdays: .thursday,
            targetWorkdays: .thursday
        )

        XCTAssertEqual(
            overlap.nextOverlapDate,
            try date(
                timezoneId: "Asia/Shanghai",
                year: 2026,
                month: 9,
                day: 10,
                hour: 9
            )
        )
    }

    func testNextOverlapUsesSecondRepeatedHourAfterFallBack() throws {
        let firstOneFortyFive = try date(
            timezoneId: "America/New_York",
            year: 2026,
            month: 11,
            day: 1,
            hour: 1,
            minute: 45
        )
        let firstOneOClock = try date(
            timezoneId: "America/New_York",
            year: 2026,
            month: 11,
            day: 1,
            hour: 1
        )

        let overlap = service.getWorkingHoursOverlap(
            timezoneId: "America/New_York",
            date: firstOneFortyFive,
            localTimezoneId: "America/New_York",
            localWorkStartMinutes: 60,
            localWorkEndMinutes: 90,
            targetWorkStartMinutes: 60,
            targetWorkEndMinutes: 90,
            localWorkdays: .everyDay,
            targetWorkdays: .everyDay
        )

        XCTAssertFalse(overlap.isCurrentlyOverlapping)
        XCTAssertEqual(
            overlap.nextOverlapDate,
            firstOneOClock.addingTimeInterval(60 * 60)
        )
    }

    func testMeetingRestDayIsNotWorkingButStillProducesDegradedSlots() throws {
        let saturday = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 22,
            hour: 12
        )
        let participant = MeetingParticipant(
            id: "sh",
            cityName: "Shanghai",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            workStartHour: 9,
            workEndHour: 18,
            workdays: .mondayToFriday,
            isLocal: true
        )

        let overlap = MeetingPlannerService.hourlyOverlap(
            participants: [participant],
            localTimezoneId: "Asia/Shanghai",
            date: saturday
        )
        XCTAssertFalse(overlap.isCurrentlyOverlapping)
        XCTAssertFalse(overlap.hourlyOverlap.contains(true))
        XCTAssertEqual(MeetingPlannerService.state(of: participant, at: saturday), .awake)

        let startOfSaturday = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 22,
            hour: 0
        )
        let slots = MeetingPlannerService.recommendedSlots(
            participants: [participant],
            localTimezoneId: "Asia/Shanghai",
            durationMinutes: 60,
            startDate: startOfSaturday,
            endDate: startOfSaturday,
            date: startOfSaturday
        )

        XCTAssertFalse(slots.isEmpty)
        XCTAssertTrue(slots.allSatisfy { $0.tier != 0 && $0.workingCount == 0 })
    }

    func testReminderWeekdaysUseCustomWorkweeksFromBothCities() throws {
        let afterSaturday = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 22,
            hour: 10
        )

        let weekdays = CityReminderScheduler.repeatWeekdays(
            after: afterSaturday,
            timezoneId: "Asia/Shanghai",
            hour: 9,
            minute: 0,
            targetTimezoneId: "Asia/Shanghai",
            localWorkdays: .mondayToFriday,
            targetWorkdays: .sundayToThursday,
            weekdayPolicy: .bothCities
        )

        XCTAssertEqual(weekdays, [2, 3, 4, 5])
    }

    @MainActor
    func testCurrentCityClockCardUsesGlobalWorkweek() throws {
        let saturday = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 22,
            hour: 10
        )
        let viewModel = ClockListViewModel()
        viewModel.currentDate = saturday

        let currentCity = CityRecordSnapshot(
            city: CityModel(
                cityName: "上海",
                cityEn: "Shanghai",
                timezoneId: "Asia/Shanghai",
                workdayMaskRaw: Workweek.mondayToFriday.rawValue
            )
        )
        let overlap = viewModel.getWorkingHoursOverlap(
            city: currentCity,
            localTimezoneId: "Asia/Shanghai",
            localCityName: "上海",
            localCityEn: "Shanghai",
            localWorkHours: WorkHours(startMinutes: 9 * 60, endMinutes: 18 * 60),
            localWorkdays: .mondayToSaturday
        )
        XCTAssertTrue(overlap.isCurrentlyOverlapping)

        let otherCity = CityRecordSnapshot(
            city: CityModel(
                cityName: "苏州",
                cityEn: "Suzhou",
                timezoneId: "Asia/Shanghai",
                workdayMaskRaw: Workweek.mondayToFriday.rawValue
            )
        )
        let otherOverlap = viewModel.getWorkingHoursOverlap(
            city: otherCity,
            localTimezoneId: "Asia/Shanghai",
            localCityName: "上海",
            localCityEn: "Shanghai",
            localWorkHours: WorkHours(startMinutes: 9 * 60, endMinutes: 18 * 60),
            localWorkdays: .mondayToSaturday
        )
        XCTAssertFalse(otherOverlap.isCurrentlyOverlapping)
    }

    @MainActor
    func testRestDayDoesNotOrphanContactableReminderTemplates() throws {
        let saturday = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 22,
            hour: 10
        )
        let city = CityModel(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "Asia/Shanghai",
            workStartMinutes: 9 * 60,
            workEndMinutes: 18 * 60,
            localWorkStartMinutes: 9 * 60,
            localWorkEndMinutes: 18 * 60,
            workdayMaskRaw: Workweek.mondayToFriday.rawValue
        )
        let viewModel = CityDetailViewModel(city: city)
        viewModel.localTimezoneId = "Asia/Shanghai"
        viewModel.currentDate = saturday
        viewModel.localWorkdays = .mondayToFriday
        viewModel.targetWorkdays = .mondayToFriday
        viewModel.reminders = [
            CityReminderGroup(
                id: UUID().uuidString,
                cityID: city.id,
                cityName: "北京",
                timezoneId: "Asia/Shanghai",
                hour: 10,
                minute: 0,
                weekdayPolicy: .bothCities,
                targetTimezoneId: "Asia/Shanghai",
                targetHour: 10,
                targetMinute: 0
            )
        ]

        XCTAssertTrue(viewModel.isLocalRestDay)
        XCTAssertTrue(viewModel.contactableLocalMinutes.contains(10 * 60))
        XCTAssertTrue(viewModel.orphanedReminders.isEmpty)
    }

    func testRelativeReachableTimeUsesRealWeekdayInsteadOfTomorrow() throws {
        let saturday = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 22,
            hour: 10
        )
        let monday = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 24,
            hour: 9
        )
        let timezone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))

        let text = DateDisplayFormat.relativeDateTime(
            monday,
            relativeTo: saturday,
            timezone: timezone,
            use24Hour: true,
            locale: Locale(identifier: "zh_CN")
        )

        XCTAssertEqual(text, "周一 09:00")
        XCTAssertFalse(text.contains(String(localized: "clock.tomorrow")))
    }

    @MainActor
    func testTargetCitySaveDoesNotOverwriteLegacyLocalHours() async throws {
        let city = CityModel(
            cityName: "纽约",
            cityEn: "New York",
            timezoneId: "America/New_York",
            workStartMinutes: 8 * 60,
            workEndMinutes: 17 * 60,
            localWorkStartMinutes: 8 * 60,
            localWorkEndMinutes: 17 * 60,
            workdayMaskRaw: Workweek.mondayToFriday.rawValue
        )
        let schema = Schema(versionedSchema: AppStoreSchemaV2.self)
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        container.mainContext.insert(city)
        try container.mainContext.save()

        let repository = CityRepository(modelContainer: container)
        let commit = try await repository.loadSnapshot()
        let displayCity = try XCTUnwrap(commit.cities.first).makeModel()
        let coordinator = CityDataCoordinator()
        coordinator.configure(repository: repository)
        await coordinator.loadIfNeeded()

        let viewModel = CityDetailViewModel(city: displayCity)
        viewModel.updateLocalSchedule(
            hours: WorkHours(startMinutes: 10 * 60, endMinutes: 19 * 60),
            workdays: .everyDay
        )
        viewModel.targetWorkStartMinutes = 9 * 60 + 30
        viewModel.targetWorkEndMinutes = 18 * 60 + 30
        viewModel.targetWorkdays = .sundayToThursday

        _ = await viewModel.saveWorkHours(using: coordinator)
        let saved = try await repository.loadSnapshot()
        let savedCity = try XCTUnwrap(saved.cities.first)

        XCTAssertEqual(savedCity.workHours, WorkHours(startMinutes: 9 * 60 + 30, endMinutes: 18 * 60 + 30))
        XCTAssertEqual(savedCity.workdays, .sundayToThursday)
        XCTAssertEqual(savedCity.localWorkHours, WorkHours(startMinutes: 8 * 60, endMinutes: 17 * 60))
    }

    @MainActor
    func testMeetingLocalParticipantUsesGlobalWorkHours() async {
        let viewModel = MeetingViewModel()
        await viewModel.loadParticipants(
            localTimezoneId: "Asia/Shanghai",
            localCityName: "上海",
            localCityEn: "Shanghai",
            localWorkHours: WorkHours(startMinutes: 10 * 60, endMinutes: 19 * 60),
            localWorkdays: .mondayToSaturday
        )

        let localParticipant = viewModel.participants.first { $0.isLocal }
        XCTAssertEqual(localParticipant?.workStartMinutes, 10 * 60)
        XCTAssertEqual(localParticipant?.workEndMinutes, 19 * 60)
        XCTAssertEqual(localParticipant?.workdays, .mondayToSaturday)
    }

    private func date(
        timezoneId: String,
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int = 0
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
