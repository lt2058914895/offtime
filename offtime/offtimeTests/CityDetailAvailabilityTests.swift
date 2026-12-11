import XCTest
@testable import offtime

@MainActor
final class CityDetailAvailabilityTests: XCTestCase {
    func testContactableRangeDurationFormattingFollowsLanguage() throws {
        let halfHour = ContactableTimeRange(
            startMinuteOfDay: 9 * 60,
            endMinuteOfDay: 9 * 60 + 30
        )
        let oneHour = ContactableTimeRange(
            startMinuteOfDay: 9 * 60,
            endMinuteOfDay: 10 * 60
        )
        let ninetyMinutes = ContactableTimeRange(
            startMinuteOfDay: 9 * 60,
            endMinuteOfDay: 10 * 60 + 30
        )
        let chinese = try localizationBundle("zh-Hans")
        let english = try localizationBundle("en")
        let french = try localizationBundle("fr")
        let japanese = try localizationBundle("ja")

        XCTAssertEqual(halfHour.durationMinutes, 30)
        XCTAssertEqual(oneHour.durationMinutes, 60)
        XCTAssertEqual(ninetyMinutes.durationMinutes, 90)

        XCTAssertEqual(halfHour.durationText(bundle: chinese), "30 分钟")
        XCTAssertEqual(oneHour.durationText(bundle: chinese), "1 小时")
        XCTAssertEqual(ninetyMinutes.durationText(bundle: chinese), "1 小时 30 分钟")
        XCTAssertEqual(ninetyMinutes.durationText(bundle: english), "1 hr 30 min")
        XCTAssertEqual(ninetyMinutes.durationText(bundle: french), "1 h 30 min")
        XCTAssertEqual(ninetyMinutes.durationText(bundle: japanese), "1時間30分")
    }

    private func localizationBundle(_ language: String) throws -> Bundle {
        let path = try XCTUnwrap(
            Bundle.main.path(forResource: language, ofType: "lproj")
        )
        return try XCTUnwrap(Bundle(path: path))
    }

    func testDisjointWorkdaysUseNoCommonWorkdayStateAndBlockReminders() async throws {
        let date = try makeDate(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 24,
            hour: 10
        )
        let city = CityModel(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "Asia/Shanghai",
            workStartMinutes: 9 * 60,
            workEndMinutes: 18 * 60,
            workdayMaskRaw: Workweek.tuesday.rawValue
        )
        let viewModel = CityDetailViewModel(city: city)
        viewModel.localTimezoneId = "Asia/Shanghai"
        viewModel.currentDate = date
        viewModel.updateLocalSchedule(
            hours: WorkHours(startMinutes: 9 * 60, endMinutes: 18 * 60),
            workdays: .monday
        )

        XCTAssertEqual(viewModel.availabilityState, .noCommonWorkday)
        XCTAssertTrue(viewModel.weeklyContactableSlots.isEmpty)
        XCTAssertTrue(viewModel.isReminderCreationUnavailable)

        let added = await viewModel.addContactableReminder(
            localMinuteOfDay: 10 * 60,
            targetMinuteOfDay: 10 * 60,
            weekdayPolicy: .bothCities
        )
        XCTAssertFalse(added)
        XCTAssertTrue(viewModel.reminderStatusIsError)
    }

    func testSharedWorkdaysWithoutTimeOverlapUseSeparateState() throws {
        let date = try makeDate(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 24,
            hour: 9
        )
        let city = CityModel(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "Asia/Shanghai",
            workStartMinutes: 15 * 60,
            workEndMinutes: 16 * 60,
            workdayMaskRaw: Workweek.mondayToFriday.rawValue
        )
        let viewModel = CityDetailViewModel(city: city)
        viewModel.localTimezoneId = "Asia/Shanghai"
        viewModel.currentDate = date
        viewModel.updateLocalSchedule(
            hours: WorkHours(startMinutes: 9 * 60, endMinutes: 10 * 60),
            workdays: .mondayToFriday
        )

        XCTAssertEqual(viewModel.availabilityState, .noCommonWorkingHours)
        XCTAssertTrue(viewModel.weeklyContactableSlots.isEmpty)
        XCTAssertTrue(viewModel.isReminderCreationUnavailable)
    }

    func testWeeklyScheduleListsOnlyContactableDays() throws {
        let date = try makeDate(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 24,
            hour: 10
        )
        let city = CityModel(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "Asia/Shanghai",
            workStartMinutes: 9 * 60,
            workEndMinutes: 18 * 60,
            workdayMaskRaw: Workweek.mondayToFriday.rawValue
        )
        let viewModel = CityDetailViewModel(city: city)
        viewModel.localTimezoneId = "Asia/Shanghai"
        viewModel.currentDate = date
        viewModel.updateLocalSchedule(
            hours: WorkHours(startMinutes: 9 * 60, endMinutes: 18 * 60),
            workdays: .mondayToFriday
        )

        let groups = viewModel.weeklyContactableScheduleGroups
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(
            groups[0].weekdays,
            [.monday, .tuesday, .wednesday, .thursday, .friday]
        )
        XCTAssertEqual(
            groups[0].ranges,
            [ContactableTimeRange(startMinuteOfDay: 9 * 60, endMinuteOfDay: 18 * 60)]
        )
        XCTAssertFalse(groups.contains { $0.ranges.isEmpty })
    }

    func testWeeklyScheduleSplitsNonContiguousCommonDays() throws {
        let targetWorkdays: Workweek = [.monday, .tuesday, .wednesday]
        let localWorkdays: Workweek = [.tuesday, .wednesday, .thursday]
        let date = try makeDate(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 24,
            hour: 10
        )
        let city = CityModel(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "Asia/Shanghai",
            workStartMinutes: 9 * 60,
            workEndMinutes: 18 * 60,
            workdayMaskRaw: targetWorkdays.rawValue
        )
        let viewModel = CityDetailViewModel(city: city)
        viewModel.localTimezoneId = "Asia/Shanghai"
        viewModel.currentDate = date
        viewModel.updateLocalSchedule(
            hours: WorkHours(startMinutes: 9 * 60, endMinutes: 18 * 60),
            workdays: localWorkdays
        )

        let groups = viewModel.weeklyContactableScheduleGroups
        XCTAssertEqual(groups.map(\.weekdays), [
            [.tuesday, .wednesday]
        ])
        XCTAssertEqual(groups[0].ranges.count, 1)
    }

    func testCrossTimezoneCanCreateCommonOccurrenceFromDisjointWeekdayMasks() throws {
        let shanghaiMonday = try makeDate(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 8,
            day: 24,
            hour: 10
        )
        let city = CityModel(
            cityName: "纽约",
            cityEn: "New York",
            timezoneId: "America/New_York",
            workStartMinutes: 0,
            workEndMinutes: MinuteTime.minutesPerDay,
            workdayMaskRaw: Workweek.sunday.rawValue
        )
        let viewModel = CityDetailViewModel(city: city)
        viewModel.localTimezoneId = "Asia/Shanghai"
        viewModel.currentDate = shanghaiMonday
        viewModel.updateLocalSchedule(
            hours: WorkHours(startMinutes: 0, endMinutes: MinuteTime.minutesPerDay),
            workdays: .monday
        )

        XCTAssertEqual(viewModel.availabilityState, .contactableNow)
        XCTAssertFalse(viewModel.weeklyContactableSlots.isEmpty)
        XCTAssertFalse(viewModel.isReminderCreationUnavailable)
    }

    func testRestDayStillBuildsWeeklyReminderTemplateWhenFutureDaysOverlap() throws {
        let saturday = try makeDate(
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
            workdayMaskRaw: Workweek.mondayToFriday.rawValue
        )
        let viewModel = CityDetailViewModel(city: city)
        viewModel.localTimezoneId = "Asia/Shanghai"
        viewModel.currentDate = saturday
        viewModel.updateLocalSchedule(
            hours: WorkHours(startMinutes: 9 * 60, endMinutes: 18 * 60),
            workdays: .mondayToFriday
        )

        guard case .todayRestDay(let nextDate) = viewModel.availabilityState else {
            return XCTFail("Expected todayRestDay")
        }
        XCTAssertNotNil(nextDate)
        XCTAssertTrue(viewModel.weeklyContactableSlots.contains {
            $0.localMinuteOfDay == 10 * 60
        })
        XCTAssertFalse(viewModel.isReminderCreationUnavailable)
    }

    func testWeeklyScheduleIncludesDSTShiftedOccurrenceFromSecondWeek() throws {
        let date = try makeDate(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 3,
            day: 2,
            hour: 10
        )
        let city = CityModel(
            cityName: "纽约",
            cityEn: "New York",
            timezoneId: "America/New_York",
            workStartMinutes: 0,
            workEndMinutes: 60,
            workdayMaskRaw: Workweek.monday.rawValue
        )
        let viewModel = CityDetailViewModel(city: city)
        viewModel.localTimezoneId = "Asia/Shanghai"
        viewModel.currentDate = date
        viewModel.updateLocalSchedule(
            hours: WorkHours(startMinutes: 12 * 60, endMinutes: 13 * 60),
            workdays: .monday
        )

        XCTAssertTrue(viewModel.weeklyContactableSlots.contains {
            $0.localMinuteOfDay == 12 * 60 && $0.targetMinuteOfDay == 0
        })
        XCTAssertEqual(
            viewModel.weeklyContactableScheduleGroups,
            [
                WeeklyContactableScheduleGroup(
                    weekdays: [.monday],
                    ranges: [
                        ContactableTimeRange(
                            startMinuteOfDay: 12 * 60,
                            endMinuteOfDay: 13 * 60
                        )
                    ]
                )
            ]
        )
    }

    func testCrossTimezoneScheduleAndNextContactShareLocalClock() throws {
        let currentDate = try makeDate(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 12,
            day: 10,
            hour: 16,
            minute: 45
        )
        let city = CityModel(
            cityName: "卡尔加里",
            cityEn: "Calgary",
            timezoneId: "America/Edmonton",
            workStartMinutes: 8 * 60,
            workEndMinutes: 22 * 60,
            workdayMaskRaw: Workweek.everyDay.rawValue
        )
        let viewModel = CityDetailViewModel(city: city)
        viewModel.localTimezoneId = "Asia/Shanghai"
        viewModel.currentDate = currentDate
        viewModel.updateLocalSchedule(
            hours: WorkHours(startMinutes: 8 * 60, endMinutes: 12 * 60),
            workdays: .everyDay
        )

        let expectedNext = try makeDate(
            timezoneId: "Asia/Shanghai",
            year: 2026,
            month: 12,
            day: 11,
            hour: 8
        )
        let localText = DateDisplayFormat.relativeDateTime(
            expectedNext,
            relativeTo: currentDate,
            timezone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")),
            use24Hour: true
        )
        let targetText = DateDisplayFormat.relativeDateTime(
            expectedNext,
            relativeTo: currentDate,
            timezone: try XCTUnwrap(TimeZone(identifier: "America/Edmonton")),
            use24Hour: true
        )

        XCTAssertEqual(viewModel.overlap.nextOverlapDate, expectedNext)
        XCTAssertTrue(viewModel.overlapStatusText.contains(localText))
        XCTAssertFalse(viewModel.overlapStatusText.contains(targetText))
        XCTAssertEqual(
            viewModel.weeklyContactableScheduleGroups.first?.ranges,
            [ContactableTimeRange(startMinuteOfDay: 8 * 60, endMinuteOfDay: 12 * 60)]
        )
    }

    private func makeDate(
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
        return try XCTUnwrap(calendar.date(
            from: DateComponents(
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: minute
            )
        ))
    }
}
