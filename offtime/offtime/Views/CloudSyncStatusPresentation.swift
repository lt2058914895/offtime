import SwiftUI

struct CloudSyncStatusPresentation {
    let text: String
    let color: Color

    static func make(
        state: CloudSyncStatusService.State,
        isUsingCloudStore: Bool
    ) -> CloudSyncStatusPresentation {
        guard isUsingCloudStore else {
            return CloudSyncStatusPresentation(
                text: String(localized: "settings.icloud.status.unavailable"),
                color: .orange
            )
        }

        switch state {
        case .checking:
            return CloudSyncStatusPresentation(
                text: String(localized: "settings.icloud.status.checking"),
                color: .secondary
            )
        case .available:
            return CloudSyncStatusPresentation(
                text: String(localized: "settings.icloud.status.enabled"),
                color: .green
            )
        case .upToDate:
            return CloudSyncStatusPresentation(
                text: String(localized: "settings.icloud.status.completed"),
                color: .green
            )
        case .syncing(let phase):
            let text: String
            switch phase {
            case .preparing:
                text = String(
                    localized: "settings.icloud.status.preparing"
                )
            case .downloading:
                text = String(
                    localized: "settings.icloud.status.downloading"
                )
            case .merging:
                text = String(
                    localized: "settings.icloud.status.syncing"
                )
            case .uploading:
                text = String(
                    localized: "settings.icloud.status.uploading"
                )
            }
            return CloudSyncStatusPresentation(
                text: text,
                color: .secondary
            )
        case .accountUnavailable:
            return CloudSyncStatusPresentation(
                text: String(localized: "settings.icloud.status.noAccount"),
                color: .orange
            )
        case .permissionDenied:
            return CloudSyncStatusPresentation(
                text: String(localized: "settings.icloud.status.permissionDenied"),
                color: .orange
            )
        case .temporarilyUnavailable:
            return CloudSyncStatusPresentation(
                text: String(localized: "settings.icloud.status.unavailable"),
                color: .orange
            )
        case .failed:
            return CloudSyncStatusPresentation(
                text: String(localized: "settings.icloud.status.failed"),
                color: .orange
            )
        }
    }
}
