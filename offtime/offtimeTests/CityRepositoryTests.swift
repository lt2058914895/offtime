import SwiftData
import XCTest
@testable import offtime

@MainActor
final class CityRepositoryTests: XCTestCase {
    private var container: ModelContainer!
    private var repository: CityRepository!

    override func setUpWithError() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV5.self)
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

    func testDeletingCityRemovesItFromParticipantGroupsAndUpdatesTimestamp() async throws {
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
        let firstCityID = try XCTUnwrap(first.cities.first?.id)
        let secondCityID = try XCTUnwrap(second.cities.last?.id)
        let originalDate = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try insertParticipantGroup(
            memberIDs: [
                firstCityID.uuidString,
                secondCityID.uuidString
            ],
            updatedAt: originalDate
        )

        _ = try await repository.deleteCity(id: firstCityID)

        let groupRepository = MeetingParticipantGroupRepository(
            modelContainer: container
        )
        let batch = try await groupRepository.loadSnapshot()
        let group = try XCTUnwrap(batch.groups.first)
        XCTAssertEqual(group.memberIDs, [secondCityID.uuidString])
        XCTAssertGreaterThan(group.updatedAt, originalDate)
    }

    func testBatchDeleteMissingCityDoesNotChangeParticipantGroups() async throws {
        let first = try await repository.addCity(
            cityName: "伦敦",
            cityEn: "London",
            timezoneId: "Europe/London",
            country: "GB"
        )
        let second = try await repository.addCity(
            cityName: "巴黎",
            cityEn: "Paris",
            timezoneId: "Europe/Paris",
            country: "FR"
        )
        let firstCityID = try XCTUnwrap(first.cities.first?.id)
        let secondCityID = try XCTUnwrap(second.cities.last?.id)
        let originalDate = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try insertParticipantGroup(
            memberIDs: [
                firstCityID.uuidString,
                secondCityID.uuidString
            ],
            updatedAt: originalDate
        )
        let groupRepository = MeetingParticipantGroupRepository(
            modelContainer: container
        )
        let originalGroups = try await groupRepository.loadSnapshot().groups

        do {
            _ = try await repository.deleteCities(
                ids: [firstCityID, UUID()]
            )
            XCTFail("A batch containing an unknown ID must be rejected")
        } catch {
            XCTAssertEqual(error as? CityError, .notFound)
        }

        let cities = try await repository.loadSnapshot()
        let groups = try await groupRepository.loadSnapshot()
        XCTAssertEqual(cities.cities.map(\.id), [firstCityID, secondCityID])
        XCTAssertEqual(groups.groups, originalGroups)
        XCTAssertEqual(groups.groups.first?.updatedAt, originalDate)
    }

    func testDeletingUnrelatedCityDoesNotChangeParticipantGroups() async throws {
        let first = try await repository.addCity(
            cityName: "纽约",
            cityEn: "New York",
            timezoneId: "America/New_York",
            country: "US"
        )
        let second = try await repository.addCity(
            cityName: "洛杉矶",
            cityEn: "Los Angeles",
            timezoneId: "America/Los_Angeles",
            country: "US"
        )
        let unrelated = try await repository.addCity(
            cityName: "首尔",
            cityEn: "Seoul",
            timezoneId: "Asia/Seoul",
            country: "KR"
        )
        let firstCityID = try XCTUnwrap(first.cities.first?.id)
        let secondCityID = try XCTUnwrap(second.cities.last?.id)
        let unrelatedCityID = try XCTUnwrap(unrelated.cities.last?.id)
        let originalDate = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try insertParticipantGroup(
            memberIDs: [
                firstCityID.uuidString,
                secondCityID.uuidString
            ],
            updatedAt: originalDate
        )

        _ = try await repository.deleteCity(id: unrelatedCityID)

        let groupRepository = MeetingParticipantGroupRepository(
            modelContainer: container
        )
        let batch = try await groupRepository.loadSnapshot()
        let group = try XCTUnwrap(batch.groups.first)
        XCTAssertEqual(
            group.memberIDs,
            [firstCityID.uuidString, secondCityID.uuidString]
        )
        XCTAssertEqual(group.updatedAt, originalDate)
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

    @discardableResult
    private func insertParticipantGroup(
        memberIDs: [String],
        updatedAt: Date
    ) throws -> UUID {
        let group = MeetingParticipantGroupModel(
            name: "测试组合",
            memberIDs: memberIDs,
            createdAt: updatedAt,
            updatedAt: updatedAt
        )
        container.mainContext.insert(group)
        try container.mainContext.save()
        return group.id
    }
}
