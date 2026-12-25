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

        // 上海周一 09:00 是纽约周日 21:00。时间轴按纽约当天计算，因此周日没有绿色区域。
        XCTAssertFalse(overlap.isCurrentlyOverlapping)
        XCTAssertFalse(overlap.halfHourlyOverlap.contains(true))
        XCTAssertEqual(overlap.currentAxisHour, 21, accuracy: 0.01)
        // 下一次可联系是纽约周一 00:00，即上海周一 12:00。
        XCTAssertEqual(
            overlap.nextOverlapDate,
            try date(
                timezoneId: "Asia/Shanghai",
                year: 2026,
                month: 8,
                day: 24,
                hour: 12
            )
        )
    }

    func testCalgaryAxisUsesTargetCityClockAndLocalNextTime() throws {
        let targetTimezoneId = "America/Edmonton"
        var targetCalendar = Calendar(identifier: .gregorian)
        targetCalendar.timeZone = try XCTUnwrap(TimeZone(identifier: targetTimezoneId))
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let shanghaiMorning = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 12,
            day: 11,
            hour: 0,
            minute: 30
        )

        let currentlyContactable = service.getWorkingHoursOverlap(
            timezoneId: targetTimezoneId,
            date: shanghaiMorning,
            localTimezoneId: "Asia/Shanghai",
            localWorkStartMinutes: 0,
            localWorkEndMinutes: MinuteTime.minutesPerDay,
            targetWorkStartMinutes: 9 * 60,
            targetWorkEndMinutes: 18 * 60,
            localWorkdays: .everyDay,
            targetWorkdays: .everyDay
        )

        // 红线与绿色段都必须使用同一绝对时刻在卡尔加里当地的钟点。
        let firstTargetHour = Double(targetCalendar.component(.hour, from: shanghaiMorning))
            + Double(targetCalendar.component(.minute, from: shanghaiMorning)) / 60
        XCTAssertEqual(currentlyContactable.currentAxisHour, firstTargetHour, accuracy: 0.01)
        XCTAssertNotEqual(
            currentlyContactable.currentAxisHour,
            Double(localCalendar.component(.hour, from: shanghaiMorning)),
            accuracy: 0.01
        )
        XCTAssertEqual(
            currentlyContactable.halfHourlyOverlap.indices.filter {
                currentlyContactable.halfHourlyOverlap[$0]
            },
            Array(18..<36)
        )
        XCTAssertTrue(
            currentlyContactable.halfHourlyOverlap[Int(currentlyContactable.currentAxisHour * 2)]
        )
        XCTAssertTrue(currentlyContactable.isCurrentlyOverlapping)
        XCTAssertNil(currentlyContactable.nextOverlapDate)

        let shanghaiAfternoon = try date(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 12,
            day: 10,
            hour: 16,
            minute: 45
        )
        let beforeWorkInCalgary = service.getWorkingHoursOverlap(
            timezoneId: targetTimezoneId,
            date: shanghaiAfternoon,
            localTimezoneId: "Asia/Shanghai",
            localWorkStartMinutes: 0,
            localWorkEndMinutes: MinuteTime.minutesPerDay,
            targetWorkStartMinutes: 9 * 60,
            targetWorkEndMinutes: 18 * 60,
            localWorkdays: .everyDay,
            targetWorkdays: .everyDay
        )
        let secondTargetHour = Double(targetCalendar.component(.hour, from: shanghaiAfternoon))
            + Double(targetCalendar.component(.minute, from: shanghaiAfternoon)) / 60
        let expectedNext = try date(
            timezoneId: targetTimezoneId,
            year: 2026,
            month: 12,
            day: 10,
            hour: 9
        )

        XCTAssertEqual(beforeWorkInCalgary.currentAxisHour, secondTargetHour, accuracy: 0.01)
        XCTAssertNotEqual(
            beforeWorkInCalgary.currentAxisHour,
            Double(localCalendar.component(.hour, from: shanghaiAfternoon)),
            accuracy: 0.01
        )
        XCTAssertFalse(
            beforeWorkInCalgary.halfHourlyOverlap[Int(beforeWorkInCalgary.currentAxisHour * 2)]
        )
        XCTAssertFalse(beforeWorkInCalgary.isCurrentlyOverlapping)
        XCTAssertEqual(beforeWorkInCalgary.nextOverlapDate, expectedNext)
        let localNextText = DateDisplayFormat.relativeDateTime(
            expectedNext,
            relativeTo: shanghaiAfternoon,
            timezone: try XCTUnwrap(localCalendar.timeZone),
            use24Hour: true,
            locale: Locale(identifier: "zh_CN")
        )
        let targetNextText = DateDisplayFormat.relativeDateTime(
            expectedNext,
            relativeTo: shanghaiAfternoon,
            timezone: try XCTUnwrap(targetCalendar.timeZone),
            use24Hour: true,
            locale: Locale(identifier: "zh_CN")
        )
        XCTAssertNotEqual(localNextText, targetNextText)
        XCTAssertEqual(
            targetNextText,
            "09:00"
        )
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
        let schema = Schema(versionedSchema: AppStoreSchemaV5.self)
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
        let suiteName = "offtime-meeting-participant-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }
        let viewModel = MeetingViewModel(defaults: defaults)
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
