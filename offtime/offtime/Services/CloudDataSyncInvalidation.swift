import Foundation

nonisolated struct CloudDataSyncRecordReference:
    Hashable,
    Sendable {
    let entityType: CloudDataSyncEntityType
    let entityID: UUID
}

nonisolated enum CloudDataSyncInvalidation {
    static let didChangeNotification = Notification.Name(
        "lt.offtime.cloudDataLocalDidChange"
    )
    static let entityTypeKey = "entityType"
    static let entityIDsKey = "entityIDs"

    static func post(
        _ entityType: CloudDataSyncEntityType,
        ids: [UUID]
    ) {
        guard !ids.isEmpty else { return }
        NotificationCenter.default.post(
            name: didChangeNotification,
            object: nil,
            userInfo: [
                entityTypeKey: entityType.rawValue,
                entityIDsKey: ids.map(\.uuidString)
            ]
        )
    }
}
