import XCTest
@testable import offtime

@MainActor
final class CurrentLocationStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var store: CurrentLocationStore!

    override func setUpWithError() throws {
        suiteName = "CurrentLocationStoreTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        store = CurrentLocationStore(defaults: defaults)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        store = nil
        defaults = nil
        suiteName = nil
    }

    func testCityRoundTripsAsOneAtomicValue() {
        let value = StoredCurrentLocation.city(
            name: "纽约",
            en: "New York",
            timezoneId: "America/New_York"
        )

        store.save(value)

        XCTAssertEqual(store.load(), value)
        XCTAssertNotNil(defaults.data(forKey: CurrentLocationStore.storageKey))
        XCTAssertNil(defaults.object(forKey: CurrentLocationStore.legacyTimezoneKey))
        XCTAssertNil(defaults.object(forKey: CurrentLocationStore.legacyNameKey))
        XCTAssertNil(defaults.object(forKey: CurrentLocationStore.legacyEnglishNameKey))
    }

    func testSystemTimezoneDoesNotPersistASpecificTimezone() {
        store.save(.city(
            name: "东京",
            en: "Tokyo",
            timezoneId: "Asia/Tokyo"
        ))
        store.save(.systemTimezone)

        XCTAssertEqual(store.load(), .systemTimezone)
    }

    func testLegacyThreeKeyValueMigratesToSingleValue() {
        defaults.set("America/New_York", forKey: CurrentLocationStore.legacyTimezoneKey)
        defaults.set("纽约", forKey: CurrentLocationStore.legacyNameKey)
        defaults.set("New York", forKey: CurrentLocationStore.legacyEnglishNameKey)

        XCTAssertEqual(
            store.load(),
            .city(
                name: "纽约",
                en: "New York",
                timezoneId: "America/New_York"
            )
        )
        XCTAssertNotNil(defaults.data(forKey: CurrentLocationStore.storageKey))
        XCTAssertNil(defaults.object(forKey: CurrentLocationStore.legacyNameKey))
    }

    func testPartialLegacyCityFallsBackToSystemTimezone() {
        defaults.set("纽约", forKey: CurrentLocationStore.legacyNameKey)

        XCTAssertEqual(store.load(), .systemTimezone)
    }

    func testInvalidStoredCityIsRejected() throws {
        let invalid = StoredCurrentLocation.city(
            name: "测试",
            en: "Test",
            timezoneId: "Invalid/Timezone"
        )
        defaults.set(
            try JSONEncoder().encode(invalid),
            forKey: CurrentLocationStore.storageKey
        )

        XCTAssertEqual(store.load(), .systemTimezone)
    }

    func testInvalidSaveDoesNotOverwriteValidLocation() {
        let valid = StoredCurrentLocation.city(
            name: "东京",
            en: "Tokyo",
            timezoneId: "Asia/Tokyo"
        )
        let invalid = StoredCurrentLocation.city(
            name: "测试",
            en: "Test",
            timezoneId: "Invalid/Timezone"
        )

        XCTAssertEqual(store.save(valid), valid)
        XCTAssertNil(store.save(invalid))
        XCTAssertEqual(store.load(), valid)
    }
}
