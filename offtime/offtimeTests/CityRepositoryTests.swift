import SwiftData
import XCTest
@testable import offtime

@MainActor
final class CityRepositoryTests: XCTestCase {
    private var container: ModelContainer!
    private var repository: CityRepository!

    override func setUpWithError() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV4.self)
        container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        repository = CityRepository(modelContainer: container)
    }

    override func tearDownWithError() throws {
        repository = nil
        container = nil
    }

    func testSnapshotContainsOnlyCommittedCitiesInSortOrder() async throws {
        let first = try await repository.addCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            country: "CN"
        )
        let second = try await repository.addCity(
            cityName: "东京",
            cityEn: "Tokyo",
            timezoneId: "Asia/Tokyo",
            country: "JP"
        )

        XCTAssertEqual(first.cities.map(\.cityEn), ["Shanghai"])
        XCTAssertEqual(second.cities.map(\.cityEn), ["Shanghai", "Tokyo"])
        XCTAssertGreaterThan(second.revision, first.revision)

        let loaded = try await repository.loadSnapshot()
        XCTAssertEqual(loaded.cities, second.cities)
        XCTAssertEqual(loaded.revision, second.revision)
    }

    func testLegacyFieldsAreMigratedEvenAfterPreviousLaunchStateExists() async throws {
        let context = container.mainContext
        let city = CityModel(
            cityName: "纽约",
            cityEn: "New York",
            timezoneId: "America/New_York",
            country: "US",
            sortIndex: 0
        )
        city.workStartMinutes = nil
        city.workEndMinutes = nil
        city.localWorkStartMinutes = nil
        city.localWorkEndMinutes = nil
        city.workdayMaskRaw = nil
        context.insert(city)
        try context.save()

        _ = try await repository.loadSnapshot()

        let migrated = try XCTUnwrap(
            try context.fetch(FetchDescriptor<CityModel>()).first
        )
        XCTAssertEqual(migrated.workStartMinutes, migrated.workStartHour * 60)
        XCTAssertEqual(migrated.workEndMinutes, migrated.workEndHour * 60)
        XCTAssertEqual(migrated.localWorkStartMinutes, migrated.localWorkStart * 60)
        XCTAssertEqual(migrated.localWorkEndMinutes, migrated.localWorkEnd * 60)
        XCTAssertEqual(migrated.workdayMaskRaw, Workweek.everyDay.rawValue)
    }

    func testAddingSameRealCityTwiceCreatesIndependentRecords() async throws {
        let first = try await repository.addCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            country: "CN"
        )

        let second = try await repository.addCity(
            cityName: "上海市",
            cityEn: "shanghai",
            timezoneId: "Asia/Shanghai",
            country: "CN",
            customName: "上海办公室"
        )

        let loaded = try await repository.loadSnapshot()
        XCTAssertEqual(loaded.cities.count, 2)
        XCTAssertNotEqual(loaded.cities[0].id, loaded.cities[1].id)
        XCTAssertEqual(loaded.cities.map(\.sortIndex), [0, 1])
        XCTAssertEqual(
            CityIdentity.key(
                cityEn: loaded.cities[0].cityEn,
                timezoneId: loaded.cities[0].timezoneId
            ),
            CityIdentity.key(
                cityEn: loaded.cities[1].cityEn,
                timezoneId: loaded.cities[1].timezoneId
            )
        )
        XCTAssertEqual(loaded.cities[1].customName, "上海办公室")
        XCTAssertGreaterThan(second.revision, first.revision)
    }

    func testCustomNameIsNormalizedWhenAddingACity() async throws {
        let collapsed = try await repository.addCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            country: "CN",
            customName: "  上海    办公室  "
        )
        XCTAssertEqual(collapsed.cities.first?.customName, "上海 办公室")

        let blank = try await repository.addCity(
            cityName: "东京",
            cityEn: "Tokyo",
            timezoneId: "Asia/Tokyo",
            country: "JP",
            customName: " \n\t "
        )
        XCTAssertNil(blank.cities.last?.customName)

        let longName = String(repeating: "城", count: 40)
        let truncated = try await repository.addCity(
            cityName: "伦敦",
            cityEn: "London",
            timezoneId: "Europe/London",
            country: "GB",
            customName: longName
        )
        XCTAssertEqual(
            truncated.cities.last?.customName,
            String(repeating: "城", count: CityDisplay.maxCustomNameLength)
        )
    }

    func testUpdateCustomNamePersistsNormalizedValueAndSkipsNoOpRevision() async throws {
        let added = try await repository.addCity(
            cityName: "纽约",
            cityEn: "New York",
            timezoneId: "America/New_York",
            country: "US"
        )
        let cityID = try XCTUnwrap(added.cities.first?.id)

        let updated = try await repository.updateCustomName(
            id: cityID,
            customName: "  纽约   团队 "
        )
        XCTAssertEqual(updated.cities.first?.customName, "纽约 团队")
        XCTAssertGreaterThan(updated.revision, added.revision)

        let unchanged = try await repository.updateCustomName(
            id: cityID,
            customName: "纽约 团队"
        )
        XCTAssertEqual(unchanged.cities, updated.cities)
        XCTAssertEqual(unchanged.revision, updated.revision)

        let cleared = try await repository.updateCustomName(
            id: cityID,
            customName: "   "
        )
        XCTAssertNil(cleared.cities.first?.customName)
        XCTAssertGreaterThan(cleared.revision, unchanged.revision)

        let loaded = try await repository.loadSnapshot()
        XCTAssertNil(loaded.cities.first?.customName)
        XCTAssertEqual(loaded.revision, cleared.revision)
    }

    func testInvalidReorderDoesNotPartiallyChangeOrder() async throws {
        try await repository.addCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            country: "CN"
        )
        let original = try await repository.addCity(
            cityName: "东京",
            cityEn: "Tokyo",
            timezoneId: "Asia/Tokyo",
            country: "JP"
        )

        do {
            try await repository.reorderCities(
                orderedIDs: [original.cities[1].id, UUID()]
            )
            XCTFail("An order containing unknown IDs must be rejected")
        } catch {
            XCTAssertEqual(error as? CityError, .invalidOrder)
        }

        let loaded = try await repository.loadSnapshot()
        XCTAssertEqual(loaded.cities, original.cities)
        XCTAssertEqual(loaded.revision, original.revision)
    }

    func testBatchDeleteIsAtomicWhenAnyCityIsMissing() async throws {
        let first = try await repository.addCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            country: "CN"
        )
        let second = try await repository.addCity(
            cityName: "东京",
            cityEn: "Tokyo",
            timezoneId: "Asia/Tokyo",
            country: "JP"
        )

        do {
            try await repository.deleteCities(
                ids: [first.cities[0].id, UUID()]
            )
            XCTFail("A batch containing an unknown ID must be rejected")
        } catch {
            XCTAssertEqual(error as? CityError, .notFound)
        }

        let loaded = try await repository.loadSnapshot()
        XCTAssertEqual(loaded.cities, second.cities)
    }

    func testWorkHoursAndWorkdaysCommitTogether() async throws {
        let added = try await repository.addCity(
            cityName: "纽约",
            cityEn: "New York",
            timezoneId: "America/New_York",
            country: "US"
        )
        let city = try XCTUnwrap(added.cities.first)
        let workHours = WorkHours(startMinutes: 9 * 60, endMinutes: 17 * 60 + 30)
        let workweek = Workweek.sundayToThursday

        let result = try await repository.updateWorkHoursAndWorkdays(
            id: city.id,
            workHours: workHours,
            workdays: workweek
        )

        XCTAssertTrue(result.workdaysChanged)
        XCTAssertEqual(result.batch.cities.first?.workHours, workHours)
        XCTAssertEqual(result.batch.cities.first?.workdays, workweek)
        XCTAssertGreaterThan(result.batch.revision, added.revision)

        let unchanged = try await repository.updateWorkHoursAndWorkdays(
            id: city.id,
            workHours: workHours,
            workdays: workweek
        )
        XCTAssertFalse(unchanged.workdaysChanged)
        XCTAssertEqual(unchanged.batch.revision, result.batch.revision)
    }

    func testConcurrentAddsAreSerializedWithoutLostRecords() async throws {
        async let shanghai = repository.addCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            country: "CN"
        )
        async let tokyo = repository.addCity(
            cityName: "东京",
            cityEn: "Tokyo",
            timezoneId: "Asia/Tokyo",
            country: "JP"
        )

        _ = try await (shanghai, tokyo)
        let loaded = try await repository.loadSnapshot()

        XCTAssertEqual(Set(loaded.cities.map(\.cityEn)), ["Shanghai", "Tokyo"])
        XCTAssertEqual(loaded.cities.map(\.sortIndex), [0, 1])
    }
}
