import XCTest
@testable import offtime

@MainActor
final class CurrentCityTargetFilteringTests: XCTestCase {
    func testClockListHidesCurrentCityButKeepsSameTimezoneTarget() {
        let viewModel = ClockListViewModel()
        let currentCity = CityRecordSnapshot(
            city: CityModel(
                cityName: "上海",
                cityEn: "Shanghai",
                timezoneId: "Asia/Shanghai"
            )
        )
        let sameTimezoneTarget = CityRecordSnapshot(
            city: CityModel(
                cityName: "苏州",
                cityEn: "Suzhou",
                timezoneId: "Asia/Shanghai"
            )
        )
        let cities = [currentCity, sameTimezoneTarget]

        let visible = viewModel.visibleCities(
            from: cities,
            currentLocation: .city(
                name: "上海",
                en: "Shanghai",
                timezoneId: "Asia/Shanghai"
            )
        )

        XCTAssertEqual(visible.map(\.id), [sameTimezoneTarget.id])
        XCTAssertTrue(cities.contains { $0.id == currentCity.id })

        let afterSwitchingCurrentCity = viewModel.visibleCities(
            from: cities,
            currentLocation: .city(
                name: "苏州",
                en: "Suzhou",
                timezoneId: "Asia/Shanghai"
            )
        )
        XCTAssertEqual(afterSwitchingCurrentCity.map(\.id), [currentCity.id])
    }

    func testClockListKeepsAllCitiesWhenUsingSystemTimezone() {
        let viewModel = ClockListViewModel()
        let beijing = CityRecordSnapshot(
            city: CityModel(
                cityName: "北京",
                cityEn: "Beijing",
                timezoneId: "Asia/Shanghai"
            )
        )
        let shanghai = CityRecordSnapshot(
            city: CityModel(
                cityName: "上海",
                cityEn: "Shanghai",
                timezoneId: "Asia/Shanghai"
            )
        )

        let visible = viewModel.visibleCities(
            from: [beijing, shanghai],
            currentLocation: .systemTimezone("Asia/Shanghai")
        )

        XCTAssertEqual(visible.map(\.id), [beijing.id, shanghai.id])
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

        let systemTimezoneViewModel = CityPickerViewModel(
            currentCityName: nil,
            currentCityEn: nil,
            currentTimezoneId: "Asia/Shanghai"
        )
        XCTAssertFalse(systemTimezoneViewModel.isCurrentCity(currentCity))
        XCTAssertFalse(systemTimezoneViewModel.isCurrentCity(sameTimezoneTarget))
    }

    func testCityPickerSearchFindsCityAndRestoresBrowseState() async throws {
        let viewModel = CityPickerViewModel()
        await viewModel.prepare()
        XCTAssertFalse(viewModel.cityGroups.isEmpty)

        viewModel.searchText = "卡尔加里"
        XCTAssertEqual(viewModel.searchText, "卡尔加里")
        XCTAssertTrue(viewModel.isSearchPending)
        for _ in 0..<40 where viewModel.isSearchPending || viewModel.searchResults.isEmpty {
            try await Task.sleep(for: .milliseconds(25))
        }

        XCTAssertFalse(viewModel.isSearchPending)
        XCTAssertTrue(viewModel.searchResults.contains {
            $0.city.cityEn == "Calgary"
                && $0.city.timezoneId == "America/Edmonton"
        })

        viewModel.searchText = ""
        XCTAssertFalse(viewModel.isSearching)
        XCTAssertFalse(viewModel.searchResults.contains {
            $0.city.cityEn == "Calgary"
        })
        XCTAssertFalse(viewModel.cityGroups.isEmpty)
    }
}
