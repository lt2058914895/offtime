import XCTest
@testable import offtime

@MainActor
final class CityRecordPresentationTests: XCTestCase {
    func testClockListShowsAllRecordsIncludingDuplicateRealCities() {
        let viewModel = ClockListViewModel()
        let firstShanghai = CityRecordSnapshot(
            city: CityModel(
                cityName: "上海",
                cityEn: "Shanghai",
                customName: "妈妈",
                timezoneId: "Asia/Shanghai"
            )
        )
        let secondShanghai = CityRecordSnapshot(
            city: CityModel(
                cityName: "上海",
                cityEn: "Shanghai",
                customName: "客户",
                timezoneId: "Asia/Shanghai",
                workStartMinutes: 20 * 60,
                workEndMinutes: 23 * 60
            )
        )
        let sameTimezoneTarget = CityRecordSnapshot(
            city: CityModel(
                cityName: "苏州",
                cityEn: "Suzhou",
                timezoneId: "Asia/Shanghai"
            )
        )
        let cities = [firstShanghai, secondShanghai, sameTimezoneTarget]

        let visible = viewModel.visibleCities(from: cities)

        XCTAssertEqual(visible.map(\.id), cities.map(\.id))
        XCTAssertEqual(Set(visible.map(\.id)).count, 3)
        XCTAssertEqual(visible.map(\.customName), ["妈妈", "客户", nil])
        XCTAssertEqual(
            visible.first?.workHours,
            WorkHours(startMinutes: 8 * 60, endMinutes: 22 * 60)
        )
        XCTAssertEqual(
            visible.dropFirst().first?.workHours,
            WorkHours(startMinutes: 20 * 60, endMinutes: 23 * 60)
        )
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
