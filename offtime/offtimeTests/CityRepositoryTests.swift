import SwiftData
import XCTest
@testable import offtime

@MainActor
final class CityRepositoryTests: XCTestCase {
    private var container: ModelContainer!
    private var repository: CityRepository!

    override func setUpWithError() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV2.self)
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

    func testDuplicateAddDoesNotCreateAnotherRecord() async throws {
        try await repository.addCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            country: "CN"
        )

        do {
            try await repository.addCity(
                cityName: "上海市",
                cityEn: "shanghai",
                timezoneId: "Asia/Shanghai",
                country: "CN"
            )
            XCTFail("Duplicate city must be rejected")
        } catch {
            XCTAssertEqual(error as? CityError, .alreadyExists)
        }

        let loaded = try await repository.loadSnapshot()
        XCTAssertEqual(loaded.cities.count, 1)
        XCTAssertEqual(loaded.cities.first?.cityName, "上海")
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
