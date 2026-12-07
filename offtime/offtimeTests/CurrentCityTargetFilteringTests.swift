import XCTest
@testable import offtime

@MainActor
final class CurrentCityTargetFilteringTests: XCTestCase {
    func testClockListHidesCurrentCityButKeepsSameTimezoneTarget() {
        let viewModel = ClockListViewModel()
        let currentCity = CityModel(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai"
        )
        let sameTimezoneTarget = CityModel(
            cityName: "苏州",
            cityEn: "Suzhou",
            timezoneId: "Asia/Shanghai"
        )
        viewModel.cities = [currentCity, sameTimezoneTarget]

        let visible = viewModel.visibleCities(
            currentCityName: "上海",
            currentCityEn: "Shanghai",
            currentTimezoneId: "Asia/Shanghai"
        )

        XCTAssertEqual(visible.map(\.id), [sameTimezoneTarget.id])
        XCTAssertTrue(viewModel.cities.contains { $0.id == currentCity.id })

        let afterSwitchingCurrentCity = viewModel.visibleCities(
            currentCityName: "苏州",
            currentCityEn: "Suzhou",
            currentTimezoneId: "Asia/Shanghai"
        )
        XCTAssertEqual(afterSwitchingCurrentCity.map(\.id), [currentCity.id])
    }

    func testCityPickerRejectsCurrentCityByIdentityNotTimezone() {
        let viewModel = CityPickerViewModel(
            currentCityName: "上海",
            currentCityEn: "Shanghai",
            currentTimezoneId: "Asia/Shanghai"
        )
        let currentCity = CitySuggestion(
            id: "shanghai",
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            country: "CN",
            continent: "Asia"
        )
        let sameTimezoneTarget = CitySuggestion(
            id: "suzhou",
            cityName: "苏州",
            cityEn: "Suzhou",
            timezoneId: "Asia/Shanghai",
            country: "CN",
            continent: "Asia"
        )

        XCTAssertTrue(viewModel.isCurrentCity(currentCity))
        XCTAssertFalse(viewModel.isCurrentCity(sameTimezoneTarget))
    }
}
