import XCTest
@testable import offtime

final class CurrentLocationTests: XCTestCase {
    func testDefaultsRepresentDeviceTimezoneWithoutInventingACity() {
        let location = AppSettings.defaults.currentLocation

        XCTAssertEqual(
            location,
            .systemTimezone(TimeZone.current.identifier)
        )
        XCTAssertNil(AppSettings.defaults.currentCityTimezoneId)
        XCTAssertNil(location.cityNames)
    }

    func testSelectedCityKeepsAllPersistedIdentityFieldsTogether() {
        var settings = AppSettings.defaults
        settings.currentCityTimezoneId = "Asia/Shanghai"
        settings.currentCityName = "上海"
        settings.currentCityEn = "Shanghai"

        XCTAssertEqual(
            settings.currentLocation,
            .city(
                name: "上海",
                en: "Shanghai",
                timezoneId: "Asia/Shanghai"
            )
        )
    }

    func testWhitespaceAndMissingEnglishNameFallBackWithoutLosingTheCity() {
        var settings = AppSettings.defaults
        settings.currentCityTimezoneId = "Asia/Tokyo"
        settings.currentCityName = "  东京  "
        settings.currentCityEn = " "

        XCTAssertEqual(
            settings.currentLocation,
            .city(
                name: "东京",
                en: "东京",
                timezoneId: "Asia/Tokyo"
            )
        )
    }

    func testSystemTimezoneHasReadableNameAndOffset() {
        let timezoneId = "Asia/Shanghai"

        XCTAssertFalse(CurrentLocation.systemTimezoneName(for: timezoneId).isEmpty)
        XCTAssertEqual(CurrentLocation.utcOffsetText(for: timezoneId), "UTC+8")
    }
}
