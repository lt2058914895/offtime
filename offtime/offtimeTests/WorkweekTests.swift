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

    func testInvalidStoredValuesFallBackToMondayToFriday() {
        XCTAssertEqual(Workweek(storedRawValue: nil), .mondayToFriday)
        XCTAssertEqual(Workweek(storedRawValue: 0), .mondayToFriday)
        XCTAssertEqual(Workweek(storedRawValue: -1), .mondayToFriday)
        XCTAssertEqual(Workweek(storedRawValue: 0b1000000 | 0b10000000), .mondayToFriday)
        XCTAssertEqual(Workweek(storedRawValue: 0b1000000), .sunday)
    }

    func testPresetMatchingFallsBackToCustom() throws {
        XCTAssertEqual(WorkweekPreset.matching(.mondayToFriday), .mondayToFriday)
        XCTAssertEqual(WorkweekPreset.matching(.sundayToThursday), .sundayToThursday)
        XCTAssertEqual(WorkweekPreset.matching(.mondayToSaturday), .mondayToSaturday)

        let custom = try XCTUnwrap(Workweek(isoDays: [1, 3, 5]))
        XCTAssertEqual(WorkweekPreset.matching(custom), .custom)
    }

    @MainActor
    func testLegacyCityWorkdaysMigrateToMondayToFriday() {
        let city = CityModel(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai"
        )

        XCTAssertNil(city.workdayMaskRaw)
        XCTAssertEqual(city.workdays, .mondayToFriday)
        XCTAssertTrue(city.migrateLegacyWorkdaysIfNeeded())
        XCTAssertEqual(city.workdayMaskRaw, Workweek.mondayToFriday.rawValue)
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
