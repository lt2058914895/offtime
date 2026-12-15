import XCTest
@testable import offtime

@MainActor
final class CityPickerSearchTests: XCTestCase {
    private func preparedViewModel() async -> CityPickerViewModel {
        let viewModel = CityPickerViewModel()
        await viewModel.prepare()
        return viewModel
    }

    private func search(_ query: String, in viewModel: CityPickerViewModel) async throws {
        viewModel.searchText = query
        for _ in 0..<40 {
            try await Task.sleep(nanoseconds: 50_000_000)
            if !viewModel.isSearchPending {
                return
            }
        }
        XCTFail("搜索超时: \(query)")
    }

    func testChinesePinyinSearchFindsForeignCity() async throws {
        let viewModel = await preparedViewModel()
        try await search("cheliyabinsike", in: viewModel)

        XCTAssertEqual(viewModel.searchResults.first?.city.cityEn, "Chelyabinsk")
        XCTAssertEqual(viewModel.searchResults.first?.city.cityName, "车里雅宾斯克")
    }

    func testAliasSearchFindsCity() async throws {
        let viewModel = await preparedViewModel()
        try await search("Antioch on Sarus", in: viewModel)

        XCTAssertEqual(viewModel.searchResults.first?.city.cityEn, "Adana")
    }

    func testExactCityMatchRanksFirst() async throws {
        let viewModel = await preparedViewModel()
        try await search("Adana", in: viewModel)

        XCTAssertEqual(viewModel.searchResults.first?.city.cityEn, "Adana")
    }

    func testRegionNameCanFindCities() async throws {
        let viewModel = await preparedViewModel()
        try await search("安大略", in: viewModel)

        XCTAssertTrue(viewModel.searchResults.contains { $0.city.cityEn == "Markham" })
    }

    func testSearchResultsAreCapped() async throws {
        let viewModel = await preparedViewModel()
        try await search("a", in: viewModel)

        XCTAssertLessThanOrEqual(viewModel.searchResults.count, 100)
    }

    func testManualSupplementPinyinSearch() async throws {
        let viewModel = await preparedViewModel()
        try await search("feisalabade", in: viewModel)

        XCTAssertEqual(viewModel.searchResults.first?.city.cityEn, "Faisalabad")
    }

    func testManualSupplementAliasSearch() async throws {
        let viewModel = await preparedViewModel()
        try await search("Gorky", in: viewModel)

        XCTAssertEqual(viewModel.searchResults.first?.city.cityEn, "Nizhny Novgorod")
    }
}
