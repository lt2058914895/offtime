import Foundation
import SQLite3
import SwiftData

struct StoreBackupManifest: Codable {
    let createdAt: Date
    let schemaVersion: String
}

private enum StoreBackupError: LocalizedError {
    case sqlite(message: String)
    case integrityCheckFailed

    var errorDescription: String? {
        switch self {
        case .sqlite(let message):
            return message
        case .integrityCheckFailed:
            return "SQLite integrity check failed"
        }
    }
}

struct PersistentStoreBackupService {
    static let defaultBackupInterval: TimeInterval = 24 * 60 * 60

    let fileManager: FileManager

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    func backupDirectory(for storeURL: URL) -> URL {
        storeURL.deletingLastPathComponent()
            .appendingPathComponent("\(storeURL.lastPathComponent)-backups", isDirectory: true)
    }

    var storeURL: URL {
        guard let applicationSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            return URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("default.store")
        }

        return applicationSupport.appendingPathComponent("default.store")
    }

    func createBackup(
        for storeURL: URL,
        date: Date = Date(),
        keepCount: Int = 5,
        schemaVersion: Schema.Version = AppStoreSchemaV7.versionIdentifier
    ) throws -> URL? {
        guard fileManager.fileExists(atPath: storeURL.path) else {
            return nil
        }

        let timestamp = Self.backupDateFormatter.string(from: date)
        let directory = backupDirectory(for: storeURL)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        removeOrphanedStagingDirectories(in: directory)

        var backupURL = directory
            .appendingPathComponent("backup-\(timestamp)", isDirectory: true)
        if fileManager.fileExists(atPath: backupURL.path) {
            backupURL = directory.appendingPathComponent(
                "backup-\(timestamp)-\(UUID().uuidString)",
                isDirectory: true
            )
        }
        let stagingURL = directory.appendingPathComponent(
            ".staging-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: stagingURL, withIntermediateDirectories: true)

        do {
            let stagedStoreURL = stagingURL.appendingPathComponent(storeURL.lastPathComponent)
            try createSQLiteSnapshot(from: storeURL, to: stagedStoreURL)
            try verifySQLiteDatabase(at: stagedStoreURL)

            let manifest = StoreBackupManifest(
                createdAt: date,
                schemaVersion: schemaVersion.description
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(manifest).write(
                to: stagingURL.appendingPathComponent("manifest.json"),
                options: .atomic
            )
            try fileManager.moveItem(at: stagingURL, to: backupURL)
        } catch {
            try? fileManager.removeItem(at: stagingURL)
            throw error
        }

        cleanupOldBackups(keepCount: keepCount, for: storeURL)
        return backupURL
    }

    /// 在打开 SwiftData 前同步复制数据库，避免复制已打开的 SQLite 文件。
    /// 通过限制备份频率，避免每次启动都在主线程复制整个数据库。
    func createBackupIfNeeded(
        for storeURL: URL,
        date: Date = Date(),
        minimumInterval: TimeInterval = Self.defaultBackupInterval,
        keepCount: Int = 5
    ) throws -> URL? {
        guard shouldCreateBackup(for: storeURL, date: date, minimumInterval: minimumInterval) else {
            return nil
        }
        return try createBackup(for: storeURL, date: date, keepCount: keepCount)
    }

    func shouldCreateBackup(
        for storeURL: URL,
        date: Date = Date(),
        minimumInterval: TimeInterval = Self.defaultBackupInterval
    ) -> Bool {
        guard fileManager.fileExists(atPath: storeURL.path) else {
            return false
        }
        guard minimumInterval > 0 else {
            return true
        }
        guard let latestBackup = latestBackup(for: storeURL),
              let manifest = manifest(for: latestBackup) else {
            return true
        }
        return date.timeIntervalSince(manifest.createdAt) >= minimumInterval
    }

    func latestBackup(for storeURL: URL) -> URL? {
        backupCandidates(for: storeURL).first
    }

    /// 恢复候选必须按新到旧排列，且清单和数据库主文件都存在。
    func backupCandidates(for storeURL: URL) -> [URL] {
        backupURLs(for: storeURL).filter {
            isStructurallyCompleteBackup($0, for: storeURL)
        }
    }

    /// 在真正覆盖当前数据库前执行 SQLite 快速完整性检查。
    func validateBackupForRestore(_ backupURL: URL, for storeURL: URL) throws {
        guard isStructurallyCompleteBackup(backupURL, for: storeURL) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [
                NSFilePathErrorKey: backupURL.path
            ])
        }
        let backupStoreURL = backupURL.appendingPathComponent(storeURL.lastPathComponent)
        try verifySQLiteDatabase(at: backupStoreURL)
    }

    func restore(_ backupURL: URL, to storeURL: URL) throws {
        let backupStoreURL = backupURL.appendingPathComponent(storeURL.lastPathComponent)
        guard fileManager.fileExists(atPath: backupStoreURL.path) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [
                NSFilePathErrorKey: backupStoreURL.path
            ])
        }

        let quarantinedURL = backupURL.appendingPathComponent(
            "replaced-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: quarantinedURL, withIntermediateDirectories: true)

        var movedItems: [(source: URL, destination: URL)] = []
        do {
            for suffix in Self.storeFileSuffixes {
                let source = Self.storeFileURL(storeURL, suffix: suffix)
                guard fileManager.fileExists(atPath: source.path) else { continue }
                let destination = quarantinedURL.appendingPathComponent(source.lastPathComponent)
                try fileManager.moveItem(at: source, to: destination)
                movedItems.append((source, destination))
            }

            try fileManager.createDirectory(
                at: storeURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            for suffix in Self.storeFileSuffixes {
                let backupFileName = Self.storeFileURL(storeURL, suffix: suffix).lastPathComponent
                let source = backupURL.appendingPathComponent(backupFileName)
                guard fileManager.fileExists(atPath: source.path) else { continue }
                try fileManager.copyItem(
                    at: source,
                    to: Self.storeFileURL(storeURL, suffix: suffix)
                )
            }
        } catch {
            for suffix in Self.storeFileSuffixes {
                try? fileManager.removeItem(
                    at: Self.storeFileURL(storeURL, suffix: suffix)
                )
            }
            for item in movedItems {
                try? fileManager.moveItem(at: item.destination, to: item.source)
            }
            throw error
        }
    }

    func quarantineCurrentStore(at storeURL: URL, date: Date = Date()) throws -> URL? {
        guard Self.storeFileSuffixes.contains(where: { suffix in
            fileManager.fileExists(atPath: Self.storeFileURL(storeURL, suffix: suffix).path)
        }) else {
            return nil
        }

        let timestamp = Self.backupDateFormatter.string(from: date)
        let quarantinedURL = backupDirectory(for: storeURL).appendingPathComponent(
            "broken-\(timestamp)-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: quarantinedURL, withIntermediateDirectories: true)

        for suffix in Self.storeFileSuffixes {
            let source = Self.storeFileURL(storeURL, suffix: suffix)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            try fileManager.moveItem(
                at: source,
                to: quarantinedURL.appendingPathComponent(source.lastPathComponent)
            )
        }
        return quarantinedURL
    }

    func cleanupOldBackups(keepCount: Int, for storeURL: URL) {
        guard keepCount >= 0 else { return }
        let backups = backupURLs(for: storeURL)
        for backup in backups.dropFirst(keepCount) {
            try? fileManager.removeItem(at: backup)
        }
    }

    func backupURLs(for storeURL: URL) -> [URL] {
        let contents = (try? fileManager.contentsOfDirectory(
            at: backupDirectory(for: storeURL),
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []

        return contents
            .filter { $0.lastPathComponent.hasPrefix("backup-") }
            .filter { url in
                (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func manifest(for backupURL: URL) -> StoreBackupManifest? {
        let manifestURL = backupURL.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(StoreBackupManifest.self, from: data)
    }

    private func isStructurallyCompleteBackup(_ backupURL: URL, for storeURL: URL) -> Bool {
        let backupStoreURL = backupURL.appendingPathComponent(storeURL.lastPathComponent)
        return manifest(for: backupURL) != nil
            && fileManager.fileExists(atPath: backupStoreURL.path)
    }

    private func removeOrphanedStagingDirectories(in directory: URL) {
        let contents = (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        for url in contents where url.lastPathComponent.hasPrefix(".staging-") {
            try? fileManager.removeItem(at: url)
        }
    }

    private func createSQLiteSnapshot(from sourceURL: URL, to destinationURL: URL) throws {
        var sourceDatabase: OpaquePointer?
        var destinationDatabase: OpaquePointer?
        defer {
            sqlite3_close_v2(sourceDatabase)
            sqlite3_close_v2(destinationDatabase)
        }

        guard sqlite3_open_v2(
            sourceURL.path,
            &sourceDatabase,
            SQLITE_OPEN_READONLY,
            nil
        ) == SQLITE_OK else {
            throw StoreBackupError.sqlite(message: sqliteMessage(sourceDatabase))
        }
        guard sqlite3_open_v2(
            destinationURL.path,
            &destinationDatabase,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE,
            nil
        ) == SQLITE_OK else {
            throw StoreBackupError.sqlite(message: sqliteMessage(destinationDatabase))
        }

        guard let backup = sqlite3_backup_init(
            destinationDatabase,
            "main",
            sourceDatabase,
            "main"
        ) else {
            throw StoreBackupError.sqlite(message: sqliteMessage(destinationDatabase))
        }

        var stepResult = sqlite3_backup_step(backup, -1)
        var retryCount = 0
        while (stepResult == SQLITE_BUSY || stepResult == SQLITE_LOCKED),
              retryCount < 100 {
            sqlite3_sleep(10)
            stepResult = sqlite3_backup_step(backup, -1)
            retryCount += 1
        }
        let finishResult = sqlite3_backup_finish(backup)
        guard stepResult == SQLITE_DONE, finishResult == SQLITE_OK else {
            throw StoreBackupError.sqlite(message: sqliteMessage(destinationDatabase))
        }
        try executeSQL(
            "PRAGMA journal_mode=DELETE",
            on: destinationDatabase
        )
    }

    private func verifySQLiteDatabase(at databaseURL: URL) throws {
        var database: OpaquePointer?
        defer { sqlite3_close_v2(database) }

        guard sqlite3_open_v2(
            databaseURL.path,
            &database,
            SQLITE_OPEN_READONLY,
            nil
        ) == SQLITE_OK else {
            throw StoreBackupError.sqlite(message: sqliteMessage(database))
        }

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(
            database,
            "PRAGMA quick_check",
            -1,
            &statement,
            nil
        ) == SQLITE_OK else {
            throw StoreBackupError.sqlite(message: sqliteMessage(database))
        }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let result = sqlite3_column_text(statement, 0),
              String(cString: result) == "ok" else {
            throw StoreBackupError.integrityCheckFailed
        }
    }

    private func sqliteMessage(_ database: OpaquePointer?) -> String {
        guard let database, let message = sqlite3_errmsg(database) else {
            return "Unknown SQLite error"
        }
        return String(cString: message)
    }

    private func executeSQL(_ sql: String, on database: OpaquePointer?) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, sql, nil, nil, &errorMessage) == SQLITE_OK else {
            let message = errorMessage.map { String(cString: $0) }
                ?? sqliteMessage(database)
            sqlite3_free(errorMessage)
            throw StoreBackupError.sqlite(message: message)
        }
    }

    private static let storeFileSuffixes = ["", "-wal", "-shm"]

    private static func storeFileURL(_ storeURL: URL, suffix: String) -> URL {
        guard !suffix.isEmpty else { return storeURL }
        return URL(fileURLWithPath: storeURL.path + suffix)
    }

    private static let backupDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()
}
