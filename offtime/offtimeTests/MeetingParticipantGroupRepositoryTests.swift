import SwiftData
import XCTest
@testable import offtime

@MainActor
final class MeetingParticipantGroupRepositoryTests: XCTestCase {
    private var container: ModelContainer!
    private var repository: MeetingParticipantGroupRepository!

    override func setUpWithError() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV7.self)
        container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        repository = MeetingParticipantGroupRepository(modelContainer: container)
    }

    override func tearDownWithError() throws {
        repository = nil
        container = nil
    }

    func testCreateRenameUpdateMembersAndDeletePersistSnapshots() async throws {
        let firstCityID = try addCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai"
        )
        let secondCityID = try addCity(
            cityName: "东京",
            cityEn: "Tokyo",
            timezoneId: "Asia/Tokyo"
        )

        let created = try await repository.create(
            name: "  核心团队  ",
            memberIDs: ["local", firstCityID.uuidString],
            isProUnlocked: false
        )
        let group = try XCTUnwrap(created.groups.first)
        XCTAssertEqual(group.name, "核心团队")
        XCTAssertEqual(
            group.memberIDs,
            ["local", firstCityID.uuidString]
        )
        XCTAssertEqual(group.sortIndex, 0)

        let renamed = try await repository.rename(
            id: group.id,
            name: "  项目组  "
        )
        XCTAssertEqual(renamed.groups.first?.name, "项目组")
        XCTAssertGreaterThan(renamed.revision, created.revision)

        let updated = try await repository.updateMembers(
            id: group.id,
            memberIDs: ["local", secondCityID.uuidString]
        )
        XCTAssertEqual(
            updated.groups.first?.memberIDs,
            ["local", secondCityID.uuidString]
        )
        XCTAssertGreaterThan(updated.revision, renamed.revision)

        let deleted = try await repository.delete(id: group.id)
        XCTAssertTrue(deleted.groups.isEmpty)
        XCTAssertGreaterThan(deleted.revision, updated.revision)
        XCTAssertTrue(
            try container.mainContext.fetch(
                FetchDescriptor<MeetingParticipantGroupModel>()
            ).isEmpty
        )
    }

    func testFreeVersionAllowsOneGroupWhileProAllowsUnlimitedGroups() async throws {
        let firstCityID = try addCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai"
        )
        let secondCityID = try addCity(
            cityName: "东京",
            cityEn: "Tokyo",
            timezoneId: "Asia/Tokyo"
        )
        let memberIDs = ["local", firstCityID.uuidString]

        let first = try await repository.create(
            name: "第一组",
            memberIDs: memberIDs,
            isProUnlocked: false
        )
        XCTAssertEqual(first.groups.count, 1)

        await assertCreateError(
            name: "免费版第二组",
            memberIDs: [firstCityID.uuidString, secondCityID.uuidString],
            expected: .freeLimitReached
        )
        let loadedGroups = try await repository.loadSnapshot().groups
        XCTAssertEqual(loadedGroups, first.groups)

        let second = try await repository.create(
            name: "Pro 第二组",
            memberIDs: [firstCityID.uuidString, secondCityID.uuidString],
            isProUnlocked: true
        )
        let third = try await repository.create(
            name: "Pro 第三组",
            memberIDs: ["local", secondCityID.uuidString],
            isProUnlocked: true
        )

        XCTAssertEqual(second.groups.count, 2)
        XCTAssertEqual(third.groups.count, 3)
        XCTAssertEqual(
            third.groups.map(\.sortIndex),
            [0, 1, 2]
        )
    }

    func testNameValidationTrimsEnforcesLengthRejectsNewlinesAndDetectsDuplicates() async throws {
        let cityID = try addCity(
            cityName: "伦敦",
            cityEn: "London",
            timezoneId: "Europe/London"
        )
        let memberIDs = ["local", cityID.uuidString]
        let maxLengthName = String(repeating: "组", count: 20)

        let created = try await repository.create(
            name: "  项目组  ",
            memberIDs: memberIDs,
            isProUnlocked: true
        )
        XCTAssertEqual(created.groups.first?.name, "项目组")

        let maxLength = try await repository.create(
            name: "  \(maxLengthName)  ",
            memberIDs: memberIDs,
            isProUnlocked: true
        )
        XCTAssertEqual(maxLength.groups.last?.name, maxLengthName)

        await assertCreateError(
            name: "   ",
            memberIDs: memberIDs,
            expected: .invalidName
        )
        await assertCreateError(
            name: "项目组\n",
            memberIDs: memberIDs,
            expected: .invalidName
        )
        await assertCreateError(
            name: String(repeating: "长", count: 21),
            memberIDs: memberIDs,
            expected: .invalidName
        )

        let mixedCase = try await repository.create(
            name: "Team",
            memberIDs: memberIDs,
            isProUnlocked: true
        )
        XCTAssertEqual(mixedCase.groups.last?.name, "Team")
        await assertCreateError(
            name: "team",
            memberIDs: memberIDs,
            expected: .duplicateName
        )
    }

    func testMembersRequireAtLeastTwoUniqueValidIDsAndKeepDistinctCityRecords() async throws {
        let firstCityID = try addCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai"
        )
        let secondCityID = try addCity(
            cityName: "上海市",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai"
        )

        let normalized = try await repository.create(
            name: "去重成员",
            memberIDs: [
                "local",
                "local",
                firstCityID.uuidString.lowercased(),
                firstCityID.uuidString,
                secondCityID.uuidString
            ],
            isProUnlocked: true
        )
        XCTAssertEqual(
            normalized.groups.first?.memberIDs,
            ["local", firstCityID.uuidString, secondCityID.uuidString]
        )

        let sameRealCity = try await repository.create(
            name: "同城两条记录",
            memberIDs: [firstCityID.uuidString, secondCityID.uuidString],
            isProUnlocked: true
        )
        XCTAssertEqual(
            sameRealCity.groups.last?.memberIDs,
            [firstCityID.uuidString, secondCityID.uuidString]
        )

        await assertCreateError(
            name: "重复后仅一人",
            memberIDs: ["local", "local"],
            expected: .insufficientMembers
        )
        await assertCreateError(
            name: "包含未知城市",
            memberIDs: ["local", UUID().uuidString],
            expected: .invalidMembers
        )
    }

    func testNoOpWritesDoNotIncrementRevision() async throws {
        let cityID = try addCity(
            cityName: "纽约",
            cityEn: "New York",
            timezoneId: "America/New_York"
        )
        let memberIDs = ["local", cityID.uuidString]
        let first = try await repository.create(
            name: "第一组",
            memberIDs: memberIDs,
            isProUnlocked: true
        )
        let second = try await repository.create(
            name: "第二组",
            memberIDs: memberIDs,
            isProUnlocked: true
        )
        let firstGroup = try XCTUnwrap(first.groups.first)
        let secondGroup = try XCTUnwrap(second.groups.last)

        let sameName = try await repository.rename(
            id: firstGroup.id,
            name: "  第一组  "
        )
        XCTAssertEqual(sameName.revision, second.revision)

        let sameMembers = try await repository.updateMembers(
            id: firstGroup.id,
            memberIDs: memberIDs
        )
        XCTAssertEqual(sameMembers.revision, second.revision)

        let sameOrder = try await repository.reorder(
            orderedIDs: [firstGroup.id, secondGroup.id]
        )
        XCTAssertEqual(sameOrder.revision, second.revision)
    }

    func testValidReorderPersistsAndInvalidReorderRollsBack() async throws {
        let cityID = try addCity(
            cityName: "巴黎",
            cityEn: "Paris",
            timezoneId: "Europe/Paris"
        )
        let memberIDs = ["local", cityID.uuidString]
        let first = try await repository.create(
            name: "一",
            memberIDs: memberIDs,
            isProUnlocked: true
        )
        let second = try await repository.create(
            name: "二",
            memberIDs: memberIDs,
            isProUnlocked: true
        )
        let third = try await repository.create(
            name: "三",
            memberIDs: memberIDs,
            isProUnlocked: true
        )
        let ids = third.groups.map(\.id)

        let reordered = try await repository.reorder(
            orderedIDs: [ids[2], ids[0], ids[1]]
        )
        XCTAssertEqual(
            reordered.groups.map(\.name),
            ["三", "一", "二"]
        )
        XCTAssertEqual(
            reordered.groups.map(\.sortIndex),
            [0, 1, 2]
        )

        let beforeInvalid = reordered
        do {
            _ = try await repository.reorder(
                orderedIDs: [ids[2], ids[0], UUID()]
            )
            XCTFail("An order containing unknown IDs must be rejected")
        } catch {
            XCTAssertEqual(
                error as? MeetingParticipantGroupError,
                .invalidOrder
            )
        }

        let loaded = try await repository.loadSnapshot()
        XCTAssertEqual(loaded.groups, beforeInvalid.groups)
    }

    func testDeleteCompactsSortIndexes() async throws {
        let cityID = try addCity(
            cityName: "柏林",
            cityEn: "Berlin",
            timezoneId: "Europe/Berlin"
        )
        let memberIDs = ["local", cityID.uuidString]
        _ = try await repository.create(
            name: "一",
            memberIDs: memberIDs,
            isProUnlocked: true
        )
        let second = try await repository.create(
            name: "二",
            memberIDs: memberIDs,
            isProUnlocked: true
        )
        let third = try await repository.create(
            name: "三",
            memberIDs: memberIDs,
            isProUnlocked: true
        )
        let thirdUpdatedAt = try XCTUnwrap(
            third.groups.first(where: { $0.name == "三" })?.updatedAt
        )
        let middleID = try XCTUnwrap(
            second.groups.first(where: { $0.name == "二" })?.id
        )

        let deleted = try await repository.delete(id: middleID)

        XCTAssertEqual(deleted.groups.map(\.name), ["一", "三"])
        XCTAssertEqual(deleted.groups.map(\.sortIndex), [0, 1])
        let thirdUpdatedAtAfterDelete = try XCTUnwrap(
            deleted.groups.first(where: { $0.name == "三" })?.updatedAt
        )
        XCTAssertGreaterThan(
            thirdUpdatedAtAfterDelete,
            thirdUpdatedAt
        )
    }

    func testUnknownGroupWritesFailWithoutChangingStoredGroups() async throws {
        let cityID = try addCity(
            cityName: "首尔",
            cityEn: "Seoul",
            timezoneId: "Asia/Seoul"
        )
        let memberIDs = ["local", cityID.uuidString]
        let created = try await repository.create(
            name: "现有组合",
            memberIDs: memberIDs,
            isProUnlocked: true
        )
        let unknownID = UUID()

        do {
            _ = try await repository.rename(id: unknownID, name: "新名称")
            XCTFail("Renaming an unknown group must fail")
        } catch {
            XCTAssertEqual(
                error as? MeetingParticipantGroupError,
                .notFound
            )
        }

        let loaded = try await repository.loadSnapshot()
        XCTAssertEqual(loaded.groups, created.groups)
    }

    func testCoordinatorRefreshObservesChangesCommittedOutsideCoordinator() async throws {
        let cityID = try addCity(
            cityName: "新加坡",
            cityEn: "Singapore",
            timezoneId: "Asia/Singapore"
        )
        let coordinator = MeetingParticipantGroupCoordinator()
        coordinator.configure(repository: repository)
        try await coordinator.loadIfNeeded()
        XCTAssertTrue(coordinator.groups.isEmpty)

        let created = try await repository.create(
            name: "外部提交",
            memberIDs: ["local", cityID.uuidString],
            isProUnlocked: true
        )
        XCTAssertTrue(coordinator.groups.isEmpty)

        try await coordinator.refresh()
        XCTAssertEqual(coordinator.groups, created.groups)
        XCTAssertGreaterThan(coordinator.revision, created.revision)
    }

    func testLoadSnapshotRefreshesGroupsChangedByCityRepository() async throws {
        let firstCityID = try addCity(
            cityName: "悉尼",
            cityEn: "Sydney",
            timezoneId: "Australia/Sydney"
        )
        let secondCityID = try addCity(
            cityName: "墨尔本",
            cityEn: "Melbourne",
            timezoneId: "Australia/Melbourne"
        )
        _ = try await repository.create(
            name: "澳洲团队",
            memberIDs: [
                "local",
                firstCityID.uuidString,
                secondCityID.uuidString
            ],
            isProUnlocked: true
        )
        _ = try await repository.loadSnapshot()

        let cityRepository = CityRepository(modelContainer: container)
        _ = try await cityRepository.deleteCity(id: firstCityID)

        let loaded = try await repository.loadSnapshot()
        XCTAssertEqual(
            loaded.groups.first?.memberIDs,
            ["local", secondCityID.uuidString]
        )
    }

    private func addCity(
        cityName: String,
        cityEn: String,
        timezoneId: String
    ) throws -> UUID {
        let id = UUID()
        let city = CityModel(
            id: id,
            cityName: cityName,
            cityEn: cityEn,
            timezoneId: timezoneId,
            country: ""
        )
        container.mainContext.insert(city)
        try container.mainContext.save()
        return id
    }

    private func assertCreateError(
        name: String,
        memberIDs: [String],
        expected: MeetingParticipantGroupError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await repository.create(
                name: name,
                memberIDs: memberIDs,
                isProUnlocked: true
            )
            XCTFail(
                "Expected \(expected), but creation succeeded",
                file: file,
                line: line
            )
        } catch {
            XCTAssertEqual(
                error as? MeetingParticipantGroupError,
                expected,
                file: file,
                line: line
            )
        }
    }
}
