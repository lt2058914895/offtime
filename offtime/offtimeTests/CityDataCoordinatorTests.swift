import SwiftData
import XCTest
@testable import offtime

@MainActor
final class CityDataCoordinatorTests: XCTestCase {
    private var container: ModelContainer!
    private var repository: CityRepository!
    private var coordinator: CityDataCoordinator!

    override func setUpWithError() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV5.self)
        container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        repository = CityRepository(modelContainer: container)
        coordinator = CityDataCoordinator()
        coordinator.configure(repository: repository)
    }

    override func tearDownWithError() throws {
        coordinator = nil
        repository = nil
        container = nil
    }

    func testSnapshotProviderDoesNotRetainCoordinator() {
        var coordinator: CityDataCoordinator? = CityDataCoordinator()
        weak var weakCoordinator = coordinator
        let provider = coordinator?.makeSnapshotProvider()

        XCTAssertEqual(provider?(), [])
        coordinator = nil
        XCTAssertNil(weakCoordinator)
        XCTAssertEqual(provider?(), [])
    }

    func testPublicationOnlyOccursAfterACommitAndKeepsLatestSnapshot() async throws {
        var publishedSnapshots: [[CityRecordSnapshot]] = []
        coordinator.onCommitted = { publishedSnapshots.append($0) }

        await coordinator.loadIfNeeded()
        XCTAssertEqual(coordinator.viewState, .idle)
        XCTAssertTrue(publishedSnapshots.isEmpty)

        try await coordinator.addCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            country: "CN"
        )

        XCTAssertEqual(coordinator.cities.map(\.cityEn), ["Shanghai"])
        XCTAssertEqual(publishedSnapshots.count, 1)
        XCTAssertEqual(publishedSnapshots.last, coordinator.cities)
        XCTAssertGreaterThan(coordinator.revision, 0)
    }

    func testNoOpCommitDoesNotPublishARevisionChange() async throws {
        await coordinator.loadIfNeeded()
        try await coordinator.addCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            country: "CN"
        )
        var publishedRevisionCount = 0
        coordinator.onCommitted = { _ in publishedRevisionCount += 1 }

        let city = try XCTUnwrap(coordinator.cities.first)
        let changed = try await coordinator.updateWorkHoursAndWorkdays(
            id: city.id,
            workHours: city.workHours,
            workdays: city.workdays
        )

        XCTAssertFalse(changed)
        XCTAssertEqual(publishedRevisionCount, 0)
    }

    func testUpdateCustomNamePublishesOnlyWhenTheNormalizedValueChanges() async throws {
        await coordinator.loadIfNeeded()
        try await coordinator.addCity(
            cityName: "上海",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            country: "CN"
        )
        let city = try XCTUnwrap(coordinator.cities.first)
        let revisionBeforeUpdate = coordinator.revision
        var publishedSnapshots: [[CityRecordSnapshot]] = []
        coordinator.onCommitted = { publishedSnapshots.append($0) }

        try await coordinator.updateCustomName(
            id: city.id,
            customName: "  上海   团队 "
        )

        XCTAssertEqual(coordinator.cities.first?.customName, "上海 团队")
        XCTAssertGreaterThan(coordinator.revision, revisionBeforeUpdate)
        XCTAssertEqual(publishedSnapshots.count, 1)
        XCTAssertEqual(publishedSnapshots.last, coordinator.cities)

        let revisionAfterUpdate = coordinator.revision
        try await coordinator.updateCustomName(
            id: city.id,
            customName: "上海 团队"
        )

        XCTAssertEqual(coordinator.revision, revisionAfterUpdate)
        XCTAssertEqual(publishedSnapshots.count, 1)
    }

    func testFailedInitialLoadCanRetryAfterRepositoryIsConfigured() async {
        let unconfigured = CityDataCoordinator()
        await unconfigured.loadIfNeeded()

        if case .failure = unconfigured.viewState {
            // Expected.
        } else {
            XCTFail("Load without a repository must fail")
        }

        unconfigured.configure(repository: repository)
        await unconfigured.loadIfNeeded()
        XCTAssertEqual(unconfigured.viewState, .idle)
    }
}
