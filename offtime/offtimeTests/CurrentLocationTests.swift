import XCTest
@testable import offtime

final class CurrentLocationTests: XCTestCase {
    func testDefaultsRepresentDeviceTimezoneWithoutInventingACity() {
        let location = AppSettings.defaults.currentLocation

        XCTAssertEqual(
            location,
            .systemTimezone(TimeZone.autoupdatingCurrent.identifier)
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

    func testApplyingValidatedLocationKeepsPersistedAndInMemoryFieldsTogether() {
        var settings = AppSettings.defaults

        settings.applyCurrentLocation(.city(
            name: "纽约",
            en: "New York",
            timezoneId: "America/New_York"
        ))
        XCTAssertEqual(
            settings.currentLocation,
            .city(name: "纽约", en: "New York", timezoneId: "America/New_York")
        )

        settings.applyCurrentLocation(.systemTimezone)
        XCTAssertNil(settings.currentCityTimezoneId)
        XCTAssertNil(settings.currentCityName)
        XCTAssertNil(settings.currentCityEn)
        XCTAssertNil(settings.currentLocation.cityNames)
    }

    func testSystemTimezoneHasReadableNameAndOffset() {
        let timezoneId = "Asia/Shanghai"

        XCTAssertFalse(CurrentLocation.systemTimezoneName(for: timezoneId).isEmpty)
        XCTAssertEqual(CurrentLocation.utcOffsetText(for: timezoneId), "UTC+8")
        XCTAssertEqual(CurrentLocation.utcOffsetText(for: "Asia/Kolkata"), "UTC+5:30")
        XCTAssertTrue(
            CurrentLocation.utcOffsetText(for: "America/St_Johns")
                .hasPrefix("UTC-3:30")
                || CurrentLocation.utcOffsetText(for: "America/St_Johns")
                    .hasPrefix("UTC-2:30")
        )
    }
}
