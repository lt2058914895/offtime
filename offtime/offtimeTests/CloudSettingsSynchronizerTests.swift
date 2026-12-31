import XCTest
@testable import offtime

@MainActor
private final class FakeCloudKeyValueStore: CloudKeyValueStore {
    var values: [String: Any] = [:]
    var setCallCount = 0

    var dictionaryRepresentation: [String: Any] {
        values
    }

    func object(forKey aKey: String) -> Any? {
        values[aKey]
    }

    func set(_ anObject: Any?, forKey aKey: String) {
        setCallCount += 1
        values[aKey] = anObject
    }

    func removeObject(forKey aKey: String) {
        values.removeValue(forKey: aKey)
    }

    @discardableResult
    func synchronize() -> Bool {
        true
    }
}

@MainActor
final class CloudSettingsSynchronizerTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "offtime-cloud-settings-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
    }

    func testFirstLaunchUploadsLocalSettingsWhenCloudIsEmpty() {
        defaults.set(true, forKey: "settings_use24Hour")
        defaults.set(2, forKey: "settings_themeMode")
        let cloudStore = FakeCloudKeyValueStore()
        let synchronizer = CloudSettingsSynchronizer(
            defaults: defaults,
            cloudStore: cloudStore
        )

        synchronizer.prepareAtLaunch()

        XCTAssertEqual(
            cloudStore.object(forKey: "sync.settings.use24Hour") as? Bool,
            true
        )
        XCTAssertEqual(
            cloudStore.object(forKey: "sync.settings.themeMode") as? Int,
            2
        )
    }

    func testExistingCloudSettingsOverrideLocalValuesOnFirstLaunch() {
        defaults.set(false, forKey: "settings_use24Hour")
        defaults.set(0, forKey: "settings_themeMode")
        let cloudStore = FakeCloudKeyValueStore()
        cloudStore.set(true, forKey: "sync.settings.use24Hour")
        cloudStore.set(2, forKey: "sync.settings.themeMode")
        let synchronizer = CloudSettingsSynchronizer(
            defaults: defaults,
            cloudStore: cloudStore
        )

        synchronizer.prepareAtLaunch()

        XCTAssertTrue(defaults.bool(forKey: "settings_use24Hour"))
        XCTAssertEqual(defaults.integer(forKey: "settings_themeMode"), 2)
    }

    func testPushCurrentValuesPropagatesRemovedCustomSetting() {
        defaults.set(true, forKey: "settings_use24Hour")
        let cloudStore = FakeCloudKeyValueStore()
        cloudStore.set(2, forKey: "sync.settings.widgetAccent")
        let synchronizer = CloudSettingsSynchronizer(
            defaults: defaults,
            cloudStore: cloudStore
        )

        synchronizer.pushCurrentValues()

        XCTAssertNil(
            cloudStore.object(forKey: "sync.settings.widgetAccent")
        )
    }

    func testPushCurrentValuesSkipsUnchangedCloudValues() {
        defaults.set(true, forKey: "settings_use24Hour")
        let cloudStore = FakeCloudKeyValueStore()
        cloudStore.set(true, forKey: "sync.settings.use24Hour")
        cloudStore.setCallCount = 0
        let synchronizer = CloudSettingsSynchronizer(
            defaults: defaults,
            cloudStore: cloudStore
        )

        synchronizer.pushCurrentValues()

        XCTAssertEqual(cloudStore.setCallCount, 0)
    }

    func testFavoriteStatesUploadAsIndependentRecords() throws {
        let state = CloudFavoriteCityState(
            cityKey: "london|europe/london",
            isFavorite: true,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let cloudStore = FakeCloudKeyValueStore()
        let synchronizer = CloudSettingsSynchronizer(
            defaults: defaults,
            cloudStore: cloudStore
        )

        synchronizer.pushFavoriteState(state)

        let favoriteEntry = try XCTUnwrap(
            cloudStore.values.first { key, _ in
                key.hasPrefix(
                    CloudSettingsSynchronizer.favoriteCloudKeyPrefix
                )
            }
        )
        let encoded = try XCTUnwrap(favoriteEntry.value as? Data)
        XCTAssertEqual(
            try CloudDataSyncCodec.decode(
                CloudFavoriteCityState.self,
                from: encoded
            ),
            state
        )
        XCTAssertEqual(
            synchronizer.favoriteStatesForMerge()[state.cityKey],
            state
        )
    }

    func testLegacyFavoriteCitiesMigrateToIndependentRecords() throws {
        let favoriteKeys = ["london|europe/london", "tokyo|asia/tokyo"]
        let cloudStore = FakeCloudKeyValueStore()
        cloudStore.set(
            favoriteKeys,
            forKey: CloudSettingsSynchronizer.legacyFavoriteCloudKey
        )
        let synchronizer = CloudSettingsSynchronizer(
            defaults: defaults,
            cloudStore: cloudStore
        )

        synchronizer.prepareAtLaunch()

        XCTAssertNil(
            cloudStore.object(
                forKey: CloudSettingsSynchronizer.legacyFavoriteCloudKey
            )
        )
        let states = synchronizer.favoriteStatesForMerge()
        XCTAssertEqual(states.count, favoriteKeys.count)
        XCTAssertTrue(favoriteKeys.allSatisfy {
            states[$0]?.isFavorite == true
        })
    }

    func testAccountChangeAppliesCloudSettingsAndFavorites() async throws {
        let cloudStore = FakeCloudKeyValueStore()
        let notificationCenter = NotificationCenter()
        let synchronizer = CloudSettingsSynchronizer(
            defaults: defaults,
            cloudStore: cloudStore,
            notificationCenter: notificationCenter
        )
        let favoriteKey = "london|europe/london"
        let favoriteState = CloudFavoriteCityState(
            cityKey: favoriteKey,
            isFavorite: true,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        cloudStore.set(true, forKey: "sync.settings.use24Hour")
        cloudStore.set(
            try CloudDataSyncCodec.encode(favoriteState),
            forKey: "sync.favorites.v1.london"
        )
        var receivedFavoriteState: CloudFavoriteCityState?
        let observer = notificationCenter.addObserver(
            forName: .cloudFavoriteStatesDidChange,
            object: nil,
            queue: .main
        ) { notification in
            let states = notification.userInfo?[
                CloudSettingsSynchronizer.favoriteStatesUserInfoKey
            ] as? [String: CloudFavoriteCityState]
            receivedFavoriteState = states?[favoriteKey]
        }
        defer {
            notificationCenter.removeObserver(observer)
        }

        withExtendedLifetime(synchronizer) {
            notificationCenter.post(
                name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                object: cloudStore,
                userInfo: [
                    NSUbiquitousKeyValueStoreChangeReasonKey:
                        NSUbiquitousKeyValueStoreAccountChange,
                    NSUbiquitousKeyValueStoreChangedKeysKey: [
                        "sync.settings.use24Hour",
                        "sync.favorites.v1.london"
                    ]
                ]
            )
        }
        await Task.yield()
        await Task.yield()

        XCTAssertTrue(defaults.bool(forKey: "settings_use24Hour"))
        XCTAssertEqual(receivedFavoriteState, favoriteState)
        withExtendedLifetime(synchronizer) {}
    }

    func testQuotaViolationDoesNotApplyExternalChanges() async {
        let cloudStore = FakeCloudKeyValueStore()
        let notificationCenter = NotificationCenter()
        let synchronizer = CloudSettingsSynchronizer(
            defaults: defaults,
            cloudStore: cloudStore,
            notificationCenter: notificationCenter
        )
        cloudStore.set(true, forKey: "sync.settings.use24Hour")

        withExtendedLifetime(synchronizer) {
            notificationCenter.post(
                name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                object: cloudStore,
                userInfo: [
                    NSUbiquitousKeyValueStoreChangeReasonKey:
                        NSUbiquitousKeyValueStoreQuotaViolationChange,
                    NSUbiquitousKeyValueStoreChangedKeysKey: [
                        "sync.settings.use24Hour"
                    ]
                ]
            )
        }
        await Task.yield()
        await Task.yield()

        XCTAssertFalse(
            defaults.bool(forKey: "settings_use24Hour")
        )
        withExtendedLifetime(synchronizer) {}
    }
}
