import XCTest
@testable import offtime

@MainActor
final class CityUsageStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "offtime-city-usage-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    private func city(_ index: Int) -> CitySuggestion {
        CitySuggestion(
            id: "test-city-\(index)",
            cityName: "测试城市\(index)",
            cityEn: "Test City \(index)",
            timezoneId: "Asia/Shanghai",
            country: "CN",
            continent: "asia"
        )
    }

    private func key(_ city: CitySuggestion) -> String {
        CityIdentity.key(cityEn: city.cityEn, timezoneId: city.timezoneId)
    }

    func testFavoriteTogglePersistsAndCanBeRemoved() {
        let store = CityUsageStore(defaults: defaults)
        let london = city(1)

        XCTAssertFalse(store.isFavorite(london))
        XCTAssertTrue(store.toggleFavorite(london))
        XCTAssertTrue(store.isFavorite(london))
        XCTAssertEqual(store.favoriteKeys, [key(london)])

        let reloaded = CityUsageStore(defaults: defaults)
        XCTAssertTrue(reloaded.isFavorite(london))
        XCTAssertEqual(reloaded.favoriteKeys, [key(london)])

        XCTAssertFalse(reloaded.toggleFavorite(london))
        XCTAssertFalse(reloaded.isFavorite(london))
        XCTAssertTrue(reloaded.favoriteKeys.isEmpty)
    }

    func testRecentCitiesDeduplicateKeepMostRecentFirstAndAreCapped() {
        let store = CityUsageStore(defaults: defaults)
        let cities = (0..<10).map(city)

        for city in cities {
            store.recordUsage(city)
        }

        XCTAssertEqual(
            store.recentKeys.count,
            CityUsageStore.maximumRecentCount
        )
        XCTAssertEqual(store.recentKeys.first, key(cities[9]))
        XCTAssertEqual(store.recentKeys.last, key(cities[2]))

        store.recordUsage(cities[5])
        XCTAssertEqual(store.recentKeys.first, key(cities[5]))
        XCTAssertEqual(
            store.recentKeys.filter { $0 == key(cities[5]) }.count,
            1
        )
        XCTAssertEqual(
            store.recentKeys.count,
            CityUsageStore.maximumRecentCount
        )

        let reloaded = CityUsageStore(defaults: defaults)
        XCTAssertEqual(reloaded.recentKeys, store.recentKeys)
    }

    func testPickerViewModelPublishesFavoriteAndRecentSections() async throws {
        let catalog = try XCTUnwrap(CityService.allCities())
        let favorite = try XCTUnwrap(catalog.first)
        let recent = try XCTUnwrap(catalog.dropFirst().first)
        let store = CityUsageStore(defaults: defaults)
        store.toggleFavorite(favorite)
        store.recordUsage(recent)
        store.recordUsage(favorite)

        let viewModel = CityPickerViewModel(usageStore: store)
        await viewModel.prepare()

        XCTAssertEqual(viewModel.favoriteCities.map(\.id), [favorite.id])
        XCTAssertEqual(viewModel.recentCities.map(\.id), [recent.id])
        XCTAssertEqual(
            viewModel.firstBrowseSectionID,
            "city-usage-favorites"
        )
    }
}
