import Foundation

nonisolated enum CloudSyncConfiguration {
    static let containerIdentifier = "iCloud.lt.offtime"
    static let storeMigrationCompletedKey =
        "cloud_sync_store_migration_completed_v1"
}

extension Notification.Name {
    static let cloudSettingsDidChangeExternally = Notification.Name(
        "lt.offtime.cloudSettingsDidChangeExternally"
    )
    static let cloudDataDidChange = Notification.Name(
        "lt.offtime.cloudDataDidChange"
    )
}
