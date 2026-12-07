import SwiftData
import XCTest
@testable import offtime

final class WorkweekTests: XCTestCase {
    func testPresetMasksUseMondayAsBitZeroAndSundayAsBitSix() {
        XCTAssertEqual(Workweek.monday.rawValue, 0b0000001)
        XCTAssertEqual(Workweek.sunday.rawValue, 0b1000000)
        XCTAssertEqual(Workweek.mondayToFriday.rawValue, 0b0011111)
        XCTAssertEqual(Workweek.sundayToThursday.rawValue, 0b1001111)
        XCTAssertEqual(Workweek.mondayToSaturday.rawValue, 0b0111111)
        XCTAssertEqual(Workweek.everyDay.rawValue, 0b1111111)
    }

    func testISODaysRoundTripAndKeepMondayFirstOrdering() throws {
        let workweek = try XCTUnwrap(Workweek(isoDays: [7, 1, 3, 1]))

        XCTAssertEqual(workweek.isoDays, [1, 3, 7])
        XCTAssertTrue(workweek.contains(.monday))
        XCTAssertTrue(workweek.contains(.wednesday))
        XCTAssertTrue(workweek.contains(.sunday))
        XCTAssertFalse(workweek.contains(.tuesday))
    }

    func testWeekdayDisplayOrderFollowsFirstWeekdayWithoutChangingStorage() {
        let mondayFirst: [WorkweekDay] = [
            .monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday
        ]

        XCTAssertEqual(WeekdayDisplayOrder.days(forFirstWeekday: 2), mondayFirst)
        XCTAssertEqual(
            WeekdayDisplayOrder.days(forFirstWeekday: 1),
            [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        )
        XCTAssertEqual(
            WeekdayDisplayOrder.days(forFirstWeekday: 7),
            [.saturday, .sunday, .monday, .tuesday, .wednesday, .thursday, .friday]
        )
        XCTAssertEqual(WeekdayDisplayOrder.days(forFirstWeekday: 0), mondayFirst)

        let workweek: Workweek = [.monday, .sunday]
        let sundayFirstSummary = workweek.summary(
            displayOrder: WeekdayDisplayOrder.days(forFirstWeekday: 1)
        )
        let expectedSummary = [WorkweekDay.sunday, .monday]
            .map(\.shortLocalizedName)
            .joined(separator: String(localized: "detail.workdays.separator"))

        XCTAssertEqual(sundayFirstSummary, expectedSummary)
        XCTAssertEqual(workweek.isoDays, [1, 7])
        XCTAssertEqual(
            workweek.rawValue,
            Workweek.monday.rawValue | Workweek.sunday.rawValue
        )
    }

    func testCalendarWeekdayConversionHandlesSunday() throws {
        let sunday = try date(
            year: 2026,
            month: 8,
            day: 23,
            hour: 12,
            timezoneId: "Asia/Shanghai"
        )
        let monday = try date(
            year: 2026,
            month: 8,
            day: 24,
            hour: 12,
            timezoneId: "Asia/Shanghai"
        )
        let timezone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))

        XCTAssertTrue(Workweek.sundayToThursday.contains(date: sunday, timeZone: timezone))
        XCTAssertFalse(Workweek.mondayToFriday.contains(date: sunday, timeZone: timezone))
        XCTAssertTrue(Workweek.mondayToFriday.contains(date: monday, timeZone: timezone))
    }

    func testInvalidStoredValuesFallBackToEveryDay() {
        XCTAssertEqual(Workweek(storedRawValue: nil), .everyDay)
        XCTAssertEqual(Workweek(storedRawValue: 0), .everyDay)
        XCTAssertEqual(Workweek(storedRawValue: -1), .everyDay)
        XCTAssertEqual(Workweek(storedRawValue: 0b1000000 | 0b10000000), .everyDay)
        XCTAssertEqual(Workweek(storedRawValue: 0b1000000), .sunday)
    }

    @MainActor
    func testEmptyWorkweekCannotBeWrittenToModelOrSettings() {
        let city = CityModel(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            workdayMaskRaw: Workweek.everyDay.rawValue
        )
        XCTAssertFalse(city.updateWorkdays(Workweek(rawValue: 0)))
        XCTAssertEqual(city.workdays, .everyDay)

        let newCity = CityModel(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "Asia/Shanghai",
            workdayMaskRaw: Workweek(rawValue: 0).rawValue
        )
        XCTAssertEqual(newCity.workdayMaskRaw, Workweek.everyDay.rawValue)

        var settings = AppSettings.defaults
        settings.localWorkdays = Workweek(rawValue: 0)
        XCTAssertEqual(settings.localWorkdays, .everyDay)
    }

    @MainActor
    func testCityServiceRejectsEmptyWorkweek() throws {
        let container = try ModelContainer(
            for: CityModel.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let city = CityModel(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            workdayMaskRaw: Workweek.everyDay.rawValue
        )
        context.insert(city)
        try context.save()

        XCTAssertThrowsError(try CityService.shared.addCity(
            cityName: "北京",
            cityEn: "Beijing",
            timezoneId: "Asia/Shanghai",
            workdays: Workweek(rawValue: 0),
            context: context
        )) { error in
            XCTAssertEqual(error as? CityError, .invalidWorkweek)
        }

        XCTAssertThrowsError(try CityService.shared.updateWorkdays(
            id: city.id,
            workdays: Workweek(rawValue: 0),
            context: context
        )) { error in
            XCTAssertEqual(error as? CityError, .invalidWorkweek)
        }
        XCTAssertEqual(city.workdays, .everyDay)
    }

    func testPresetMatchingFallsBackToCustom() throws {
        XCTAssertEqual(WorkweekPreset.matching(.mondayToFriday), .mondayToFriday)
        XCTAssertEqual(WorkweekPreset.matching(.sundayToThursday), .sundayToThursday)
        XCTAssertEqual(WorkweekPreset.matching(.mondayToSaturday), .mondayToSaturday)

        let custom = try XCTUnwrap(Workweek(isoDays: [1, 3, 5]))
        XCTAssertEqual(WorkweekPreset.matching(custom), .custom)
    }

    @MainActor
    func testLegacyCityWorkdaysMigrateToEveryDay() {
        let city = CityModel(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai"
        )

        XCTAssertNil(city.workdayMaskRaw)
        XCTAssertEqual(city.workdays, .everyDay)
        XCTAssertTrue(city.migrateLegacyWorkdaysIfNeeded())
        XCTAssertEqual(city.workdayMaskRaw, Workweek.everyDay.rawValue)
        XCTAssertFalse(city.migrateLegacyWorkdaysIfNeeded())
    }

    private func date(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        timezoneId: String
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
                    hour: hour
                )
            )
        )
    }
}
