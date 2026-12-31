import Combine
import Foundation
import os

@MainActor
final class CloudSyncStatusService: ObservableObject {
    static let shared = CloudSyncStatusService()

    enum SyncPhase: Equatable {
        case preparing
        case downloading
        case merging
        case uploading
    }

    enum State: Equatable {
        case checking
        case available
        case syncing(SyncPhase)
        case upToDate(Date)
        case accountUnavailable
        case permissionDenied
        case temporarilyUnavailable
        case failed

        var isSyncing: Bool {
            if case .syncing = self {
                return true
            }
            return false
        }
    }

    @Published private(set) var state: State = .checking
    @Published private(set) var failureDetail: String?

    private let logger = Logger(
        subsystem: "lt.offtime",
        category: "CloudSyncStatus"
    )

    func reportSyncing(
        _ phase: SyncPhase = .merging
    ) {
        state = .syncing(phase)
        failureDetail = nil
    }

    func reportSuccess(at date: Date = Date()) {
        state = .upToDate(date)
        failureDetail = nil
    }

    func reportFailure(
        _ error: Error,
        operation: String = "unknown"
    ) {
        let nsError = error as NSError
        logger.error(
            "iCloud Documents sync failed at \(operation, privacy: .public): domain=\(nsError.domain, privacy: .public), code=\(nsError.code, privacy: .public), detail=\(error.localizedDescription, privacy: .public)"
        )

        if let syncError = error as? CloudDataSyncError {
            switch syncError {
            case .ubiquityContainerUnavailable:
                state = .permissionDenied
                failureDetail = String(
                    localized: "icloud.sync.failure.containerUnavailable"
                )
            case .downloadPending:
                state = .temporarilyUnavailable
                failureDetail = String(
                    localized: "icloud.sync.failure.downloadPending"
                )
            case .uploadPending:
                state = .temporarilyUnavailable
                failureDetail = String(
                    localized: "icloud.sync.failure.uploadPending"
                )
            default:
                state = .failed
                failureDetail = String(
                    localized: "icloud.sync.failure.generic"
                )
            }
        } else if nsError.domain == NSCocoaErrorDomain
            && (
                nsError.code == NSFileReadNoPermissionError
                    || nsError.code == NSFileWriteNoPermissionError
            ) {
            state = .permissionDenied
            failureDetail = nil
        } else {
            state = .failed
            failureDetail = String(
                localized: "icloud.sync.failure.generic"
            )
        }
    }

}
