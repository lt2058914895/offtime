import XCTest
@testable import offtime

@MainActor
final class MeetingViewModelTests: XCTestCase {
    private enum DefaultsKey {
        static let selectedIDs = "meeting_selectedParticipantIDs"
        static let legacySelectedIDs = "meeting_lastSelectedParticipantIDs"
        static let appliedGroupID = "meeting_appliedParticipantGroupID"
    }

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "offtime-meeting-view-model-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
    }

    func testNewSelectionKeyRestoresAndOverridesLegacySelection() async {
        let firstCity = citySnapshot(cityName: "东京")
        let secondCity = citySnapshot(cityName: "伦敦")
        defaults.set(
            ["local", firstCity.id.uuidString],
            forKey: DefaultsKey.selectedIDs
        )
        defaults.set(
            ["local", secondCity.id.uuidString],
            forKey: DefaultsKey.legacySelectedIDs
        )
        let viewModel = MeetingViewModel(defaults: defaults)

        await load(viewModel, cities: [firstCity, secondCity])

        XCTAssertEqual(
            viewModel.selectedIDs,
            ["local", firstCity.id.uuidString]
        )
        XCTAssertEqual(
            Set(
                defaults.stringArray(
                    forKey: DefaultsKey.selectedIDs
                ) ?? []
            ),
            ["local", firstCity.id.uuidString]
        )
    }

    func testLegacySelectionRestoresAndIsWrittenToTheNewKey() async {
        let city = citySnapshot(cityName: "巴黎")
        let expectedSelection: Set<String> = [
            "local",
            city.id.uuidString
        ]
        defaults.set(
            Array(expectedSelection),
            forKey: DefaultsKey.legacySelectedIDs
        )
        let viewModel = MeetingViewModel(defaults: defaults)

        await load(viewModel, cities: [city])

        XCTAssertEqual(viewModel.selectedIDs, expectedSelection)
        XCTAssertEqual(
            Set(
                defaults.stringArray(
                    forKey: DefaultsKey.selectedIDs
                ) ?? []
            ),
            expectedSelection
        )
    }

    func testLegacySelectionFallsBackToFirstThreeWhenAllIDsAreInvalid() async {
        let cities = [
            citySnapshot(cityName: "东京"),
            citySnapshot(cityName: "伦敦"),
            citySnapshot(cityName: "巴黎"),
            citySnapshot(cityName: "纽约")
        ]
        defaults.set(
            [UUID().uuidString, "removed-city"],
            forKey: DefaultsKey.legacySelectedIDs
        )
        let viewModel = MeetingViewModel(defaults: defaults)

        await load(viewModel, cities: cities)

        let expectedSelection: Set<String> = [
            "local",
            cities[0].id.uuidString,
            cities[1].id.uuidString
        ]
        XCTAssertEqual(viewModel.selectedIDs, expectedSelection)
        XCTAssertEqual(
            Set(
                defaults.stringArray(
                    forKey: DefaultsKey.selectedIDs
                ) ?? []
            ),
            expectedSelection
        )
    }

    func testExplicitEmptySelectionIsNotReplacedByLegacyOrDefaultSelection() async {
        let city = citySnapshot(cityName: "首尔")
        defaults.set(
            [String](),
            forKey: DefaultsKey.selectedIDs
        )
        defaults.set(
            ["local", city.id.uuidString],
            forKey: DefaultsKey.legacySelectedIDs
        )
        let viewModel = MeetingViewModel(defaults: defaults)

        await load(viewModel, cities: [city])

        XCTAssertTrue(viewModel.selectedIDs.isEmpty)
        XCTAssertEqual(
            defaults.stringArray(forKey: DefaultsKey.selectedIDs),
            []
        )
    }

    func testToggleAndClearPersistImmediately() async {
        let cities = [
            citySnapshot(cityName: "东京"),
            citySnapshot(cityName: "伦敦"),
            citySnapshot(cityName: "巴黎")
        ]
        let viewModel = MeetingViewModel(defaults: defaults)
        await load(viewModel, cities: cities)
        let fourthParticipant = citySnapshot(cityName: "纽约")
        let reloadedCities = cities + [fourthParticipant]
        await load(viewModel, cities: reloadedCities)
        let participant = try! XCTUnwrap(
            viewModel.participants.first {
                $0.id == fourthParticipant.id.uuidString
            }
        )
        XCTAssertFalse(viewModel.selectedIDs.contains(participant.id))

        viewModel.toggleParticipant(participant)

        XCTAssertTrue(viewModel.selectedIDs.contains(participant.id))
        XCTAssertTrue(
            defaults.stringArray(
                forKey: DefaultsKey.selectedIDs
            )?.contains(participant.id) == true
        )

        let restored = MeetingViewModel(defaults: defaults)
        await load(restored, cities: reloadedCities)
        XCTAssertEqual(restored.selectedIDs, viewModel.selectedIDs)

        restored.clearSelectedParticipants()
        XCTAssertTrue(restored.selectedIDs.isEmpty)
        XCTAssertEqual(
            defaults.stringArray(forKey: DefaultsKey.selectedIDs),
            []
        )
    }

    func testReloadingCitiesRemovesAndPersistsInvalidSelectedIDs() async {
        let firstCity = citySnapshot(cityName: "东京")
        let removedCity = citySnapshot(cityName: "伦敦")
        let viewModel = MeetingViewModel(defaults: defaults)
        await load(viewModel, cities: [firstCity, removedCity])
        viewModel.selectedIDs = [
            "local",
            firstCity.id.uuidString,
            removedCity.id.uuidString
        ]
        viewModel.saveSelectedParticipantIDs()

        await load(viewModel, cities: [firstCity])

        XCTAssertEqual(
            viewModel.selectedIDs,
            ["local", firstCity.id.uuidString]
        )
        let persisted = Set(
            defaults.stringArray(
                forKey: DefaultsKey.selectedIDs
            ) ?? []
        )
        XCTAssertFalse(persisted.contains(removedCity.id.uuidString))
        XCTAssertEqual(
            persisted,
            ["local", firstCity.id.uuidString]
        )
    }

    func testGroupEvaluationAndApplyTrackAppliedModifiedAndNeedsUpdateStates() async {
        let firstCity = citySnapshot(cityName: "东京")
        let secondCity = citySnapshot(cityName: "伦敦")
        let thirdCity = citySnapshot(cityName: "巴黎")
        let viewModel = MeetingViewModel(defaults: defaults)
        await load(
            viewModel,
            cities: [firstCity, secondCity, thirdCity]
        )
        let group = makeGroup(
            memberIDs: [
                "local",
                firstCity.id.uuidString,
                secondCity.id.uuidString
            ]
        )

        let initial = viewModel.evaluateParticipantGroup(group)
        XCTAssertEqual(
            initial.validMemberIDs,
            ["local", firstCity.id.uuidString, secondCity.id.uuidString]
        )
        XCTAssertFalse(initial.needsUpdate)
        XCTAssertFalse(initial.isApplied)
        XCTAssertFalse(initial.isModified)

        XCTAssertTrue(viewModel.applyParticipantGroup(group))
        XCTAssertEqual(viewModel.appliedGroupID, group.id)
        XCTAssertEqual(
            viewModel.selectedIDs,
            Set(initial.validMemberIDs)
        )
        XCTAssertFalse(viewModel.evaluateParticipantGroup(group).isModified)

        let thirdParticipant = try! XCTUnwrap(
            viewModel.participants.first {
                $0.id == thirdCity.id.uuidString
            }
        )
        viewModel.toggleParticipant(thirdParticipant)
        let modified = viewModel.evaluateParticipantGroup(group)
        XCTAssertTrue(modified.isApplied)
        XCTAssertTrue(modified.isModified)

        XCTAssertTrue(viewModel.applyParticipantGroup(group))
        XCTAssertFalse(viewModel.evaluateParticipantGroup(group).isModified)

        let needsUpdate = makeGroup(
            memberIDs: [
                "local",
                firstCity.id.uuidString,
                UUID().uuidString
            ]
        )
        let needsUpdateEvaluation =
            viewModel.evaluateParticipantGroup(needsUpdate)
        XCTAssertTrue(needsUpdateEvaluation.needsUpdate)
        XCTAssertFalse(viewModel.applyParticipantGroup(needsUpdate))
        XCTAssertEqual(viewModel.appliedGroupID, group.id)
    }

    func testDeletingAppliedGroupKeepsSelectionAndClearsAppliedID() async {
        let city = citySnapshot(cityName: "柏林")
        let viewModel = MeetingViewModel(defaults: defaults)
        await load(viewModel, cities: [city])
        let group = makeGroup(
            memberIDs: ["local", city.id.uuidString]
        )
        XCTAssertTrue(viewModel.applyParticipantGroup(group))
        let selectedBeforeDelete = viewModel.selectedIDs

        viewModel.reconcileAppliedGroup(with: [group])
        XCTAssertEqual(viewModel.appliedGroupID, group.id)

        viewModel.reconcileAppliedGroup(with: [])

        XCTAssertEqual(viewModel.selectedIDs, selectedBeforeDelete)
        XCTAssertNil(viewModel.appliedGroupID)
        XCTAssertNil(
            defaults.string(forKey: DefaultsKey.appliedGroupID)
        )
        XCTAssertNil(
            MeetingViewModel(defaults: defaults).appliedGroupID
        )
    }

    func testAppliedGroupIDRestoresFromDefaultsAndSurvivesMatchingReconciliation() async {
        let city = citySnapshot(cityName: "新加坡")
        let group = makeGroup(
            id: UUID(),
            memberIDs: ["local", city.id.uuidString]
        )
        defaults.set(
            group.id.uuidString,
            forKey: DefaultsKey.appliedGroupID
        )
        defaults.set(
            Array(group.memberIDs),
            forKey: DefaultsKey.selectedIDs
        )
        let viewModel = MeetingViewModel(defaults: defaults)

        XCTAssertEqual(viewModel.appliedGroupID, group.id)
        await load(viewModel, cities: [city])
        XCTAssertEqual(
            viewModel.evaluateParticipantGroup(group).isApplied,
            true
        )

        viewModel.reconcileAppliedGroup(with: [group])

        XCTAssertEqual(viewModel.appliedGroupID, group.id)
        XCTAssertEqual(
            defaults.string(forKey: DefaultsKey.appliedGroupID),
            group.id.uuidString
        )
    }

    private func load(
        _ viewModel: MeetingViewModel,
        cities: [CityRecordSnapshot]
    ) async {
        await viewModel.loadParticipants(
            localTimezoneId: "Asia/Shanghai",
            localCityName: "上海",
            localCityEn: "Shanghai",
            localWorkHours: WorkHours(
                startMinutes: 9 * 60,
                endMinutes: 18 * 60
            ),
            localWorkdays: .everyDay,
            cities: cities
        )
    }

    private func citySnapshot(
        cityName: String,
        cityEn: String = "Test City"
    ) -> CityRecordSnapshot {
        let city = CityModel(
            cityName: cityName,
            cityEn: cityEn,
            timezoneId: "Asia/Shanghai",
            workStartMinutes: 9 * 60,
            workEndMinutes: 18 * 60,
            workdayMaskRaw: Workweek.everyDay.rawValue
        )
        return CityRecordSnapshot(city: city)
    }

    private func makeGroup(
        id: UUID = UUID(),
        name: String = "常用组合",
        memberIDs: [String]
    ) -> MeetingParticipantGroupSnapshot {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let group = MeetingParticipantGroupModel(
            id: id,
            name: name,
            memberIDs: memberIDs,
            sortIndex: 0,
            createdAt: date,
            updatedAt: date
        )
        return MeetingParticipantGroupSnapshot(group: group)
    }
}
