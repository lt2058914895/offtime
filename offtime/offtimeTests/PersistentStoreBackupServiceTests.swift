import SQLite3
import SwiftData
import XCTest
@testable import offtime

final class PersistentStoreBackupServiceTests: XCTestCase {
    private var rootURL: URL!
    private var storeURL: URL!
    private var service: PersistentStoreBackupService!

    override func setUpWithError() throws {
        rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("offtime-backup-tests-\(UUID().uuidString)", isDirectory: true)
        storeURL = rootURL.appendingPathComponent("default.store")
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        service = PersistentStoreBackupService()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: rootURL)
        rootURL = nil
        storeURL = nil
        service = nil
    }

    @MainActor
    func testCreateBackupCreatesConsistentDatabaseAndManifest() throws {
        try writeStore(value: "database")

        let backup = try service.createBackup(
            for: storeURL,
            date: date(year: 2026, month: 9, day: 5),
            keepCount: 3
        )

        let backupURL = try XCTUnwrap(backup)
        XCTAssertEqual(backupURL.lastPathComponent, "backup-20260905-000000-000")
        let backupStoreURL = backupURL.appendingPathComponent("default.store")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupStoreURL.path))
        XCTAssertEqual(try readStoreValue(at: backupStoreURL), "database")

        let manifestData = try Data(
            contentsOf: backupURL.appendingPathComponent("manifest.json")
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(StoreBackupManifest.self, from: manifestData)
        XCTAssertEqual(manifest.schemaVersion, AppStoreSchemaV7.versionIdentifier.description)
        XCTAssertFalse(
            try FileManager.default.contentsOfDirectory(
                atPath: service.backupDirectory(for: storeURL).path
            )
                .contains(where: { $0.hasPrefix(".staging-") })
        )
    }

    func testCreateBackupIfNeededCreatesFirstBackup() throws {
        try writeStore(value: "database")

        let backup = try service.createBackupIfNeeded(
            for: storeURL,
            date: date(year: 2026, month: 9, day: 5)
        )

        XCTAssertNotNil(backup)
        XCTAssertEqual(service.backupURLs(for: storeURL).count, 1)
    }

    func testCreateBackupIfNeededSkipsBackupWithinMinimumInterval() throws {
        try writeStore(value: "database")
        _ = try service.createBackupIfNeeded(
            for: storeURL,
            date: date(year: 2026, month: 9, day: 5),
            minimumInterval: 24 * 60 * 60
        )

        let backup = try service.createBackupIfNeeded(
            for: storeURL,
            date: date(year: 2026, month: 9, day: 5, hour: 23),
            minimumInterval: 24 * 60 * 60
        )

        XCTAssertNil(backup)
        XCTAssertEqual(service.backupURLs(for: storeURL).count, 1)
    }

    func testCreateBackupIfNeededCreatesBackupAfterMinimumInterval() throws {
        try writeStore(value: "database")
        _ = try service.createBackupIfNeeded(
            for: storeURL,
            date: date(year: 2026, month: 9, day: 5),
            minimumInterval: 24 * 60 * 60
        )

        let backup = try service.createBackupIfNeeded(
            for: storeURL,
            date: date(year: 2026, month: 9, day: 6),
            minimumInterval: 24 * 60 * 60
        )

        XCTAssertNotNil(backup)
        XCTAssertEqual(service.backupURLs(for: storeURL).count, 2)
    }

    func testLatestBackupReturnsNewestCompleteBackup() throws {
        try writeStore(value: "database")

        let older = try service.createBackup(
            for: storeURL,
            date: date(year: 2026, month: 9, day: 4),
            keepCount: 3
        )
        let newer = try service.createBackup(
            for: storeURL,
            date: date(year: 2026, month: 9, day: 5),
            keepCount: 3
        )

        XCTAssertEqual(service.latestBackup(for: storeURL), newer)
        XCTAssertNotEqual(service.latestBackup(for: storeURL), older)
    }

    func testIncompleteNewestBackupIsSkippedForRestore() throws {
        try writeStore(value: "database")
        let older = try XCTUnwrap(try service.createBackup(
            for: storeURL,
            date: date(year: 2026, month: 9, day: 4),
            keepCount: 5
        ))
        let incomplete = service.backupDirectory(for: storeURL)
            .appendingPathComponent("backup-20260905-000000-000", isDirectory: true)
        try FileManager.default.createDirectory(at: incomplete, withIntermediateDirectories: true)
        try Data("partial".utf8).write(
            to: incomplete.appendingPathComponent("default.store")
        )

        XCTAssertEqual(service.latestBackup(for: storeURL), older)
        XCTAssertEqual(service.backupCandidates(for: storeURL), [older])
    }

    func testCleanupOldBackupsKeepsRequestedCount() throws {
        try writeStore(value: "database")
        for day in [1, 2, 3] {
            _ = try service.createBackup(
                for: storeURL,
                date: date(year: 2026, month: 9, day: day),
                keepCount: 5
            )
        }

        service.cleanupOldBackups(keepCount: 2, for: storeURL)

        XCTAssertEqual(service.backupURLs(for: storeURL).count, 2)
        XCTAssertEqual(
            service.latestBackup(for: storeURL)?.lastPathComponent,
            "backup-20260903-000000-000"
        )
    }

    func testRestoreReplacesStoreAndQuarantinesReplacedDatabase() throws {
        try writeStore(value: "database")
        let backup = try XCTUnwrap(try service.createBackup(
            for: storeURL,
            date: date(year: 2026, month: 9, day: 5),
            keepCount: 3
        ))

        try writeStore(value: "broken-database")
        try service.validateBackupForRestore(backup, for: storeURL)
        try service.restore(backup, to: storeURL)

        XCTAssertEqual(try readStoreValue(at: storeURL), "database")

        let replacedDirectory = try XCTUnwrap(try FileManager.default.contentsOfDirectory(
            at: backup,
            includingPropertiesForKeys: [.isDirectoryKey]
        )
        .filter { $0.lastPathComponent.hasPrefix("replaced-") }
        .first)
        XCTAssertEqual(
            try readStoreValue(at: replacedDirectory.appendingPathComponent("default.store")),
            "broken-database"
        )
    }

    func testValidateBackupRejectsCorruptSQLiteFile() throws {
        try writeStore(value: "database")
        let backup = try XCTUnwrap(try service.createBackup(
            for: storeURL,
            date: date(year: 2026, month: 9, day: 5),
            keepCount: 3
        ))
        try Data("not-a-sqlite-database".utf8).write(
            to: backup.appendingPathComponent("default.store")
        )

        XCTAssertThrowsError(
            try service.validateBackupForRestore(backup, for: storeURL)
        )
    }

    @MainActor
    func testBackupFromLiveSwiftDataStoreCanBeOpened() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV7.self)
        do {
            let container = try ModelContainer(
                for: schema,
                migrationPlan: AppStoreMigrationPlan.self,
                configurations: [ModelConfiguration(schema: schema, url: storeURL)]
            )
            container.mainContext.insert(CityModel(
                cityName: "东京",
                cityEn: "Tokyo",
                timezoneId: "Asia/Tokyo",
                country: "JP"
            ))
            try container.mainContext.save()
        }

        let backup = try XCTUnwrap(try service.createBackup(
            for: storeURL,
            date: date(year: 2026, month: 9, day: 5),
            keepCount: 3
        ))
        try service.validateBackupForRestore(backup, for: storeURL)

        let restoredContainer = try ModelContainer(
            for: schema,
            migrationPlan: AppStoreMigrationPlan.self,
            configurations: [
                ModelConfiguration(
                    schema: schema,
                    url: backup.appendingPathComponent("default.store")
                )
            ]
        )
        let cities = try restoredContainer.mainContext.fetch(
            FetchDescriptor<CityModel>()
        )
        XCTAssertEqual(cities.map(\.cityEn), ["Tokyo"])
    }

    func testMigrationPlanRegistersAllSchemasThroughCurrentVersion() {
        XCTAssertEqual(
            AppStoreMigrationPlan.schemas.map { ObjectIdentifier($0) },
            [
                ObjectIdentifier(AppStoreSchemaV1.self),
                ObjectIdentifier(AppStoreSchemaV2.self),
                ObjectIdentifier(AppStoreSchemaV3.self),
                ObjectIdentifier(AppStoreSchemaV4.self),
                ObjectIdentifier(AppStoreSchemaV5.self),
                ObjectIdentifier(AppStoreSchemaV6.self),
                ObjectIdentifier(AppStoreSchemaV7.self)
            ]
        )
        XCTAssertEqual(AppStoreMigrationPlan.stages.count, 6)
        XCTAssertEqual(AppStoreSchemaV1.models.count, 3)
        XCTAssertEqual(AppStoreSchemaV2.models.count, 3)
        XCTAssertEqual(AppStoreSchemaV3.models.count, 3)
        XCTAssertEqual(AppStoreSchemaV4.models.count, 3)
        XCTAssertEqual(AppStoreSchemaV5.models.count, 4)
        XCTAssertEqual(AppStoreSchemaV6.models.count, 4)
        XCTAssertEqual(AppStoreSchemaV7.models.count, 4)
    }

    private func writeStore(value: String) throws {
        try removeStoreFiles()

        var database: OpaquePointer?
        guard sqlite3_open_v2(
            storeURL.path,
            &database,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE,
            nil
        ) == SQLITE_OK else {
            throw sqliteError(database)
        }
        defer { sqlite3_close_v2(database) }

        try execute("PRAGMA journal_mode=WAL", database: database)
        try execute(
            "CREATE TABLE entries (value TEXT NOT NULL)",
            database: database
        )
        try execute(
            "INSERT INTO entries (value) VALUES ('\(value)')",
            database: database
        )
    }

    private func readStoreValue(at url: URL) throws -> String {
        var database: OpaquePointer?
        guard sqlite3_open_v2(
            url.path,
            &database,
            SQLITE_OPEN_READONLY,
            nil
        ) == SQLITE_OK else {
            throw sqliteError(database)
        }
        defer { sqlite3_close_v2(database) }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            database,
            "SELECT value FROM entries LIMIT 1",
            -1,
            &statement,
            nil
        ) == SQLITE_OK else {
            throw sqliteError(database)
        }
        defer { sqlite3_finalize(statement) }

        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0) else {
            throw sqliteError(database)
        }
        return String(cString: value)
    }

    private func execute(_ sql: String, database: OpaquePointer?) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, sql, nil, nil, &errorMessage) == SQLITE_OK else {
            let message = errorMessage.map { String(cString: $0) }
                ?? "Unknown SQLite error"
            sqlite3_free(errorMessage)
            throw NSError(
                domain: "PersistentStoreBackupServiceTests",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        }
    }

    private func sqliteError(_ database: OpaquePointer?) -> NSError {
        let message = database.map { String(cString: sqlite3_errmsg($0)) }
            ?? "Unknown SQLite error"
        return NSError(
            domain: "PersistentStoreBackupServiceTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }

    private func removeStoreFiles() throws {
        for suffix in ["", "-wal", "-shm"] {
            let url = URL(fileURLWithPath: storeURL.path + suffix)
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    private func date(year: Int, month: Int, day: Int, hour: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar.date(from: components) ?? Date()
    }
}
