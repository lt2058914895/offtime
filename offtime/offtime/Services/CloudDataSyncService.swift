import Combine
import Foundation
import SwiftData
import os

private nonisolated struct CloudEntityReadRequest: Sendable {
    let recordName: String
    let mainURL: URL
    let candidateURLs: [URL]
}

/// 使用 App 专属 iCloud Drive 容器同步业务数据。
///
/// 该方案不依赖 CloudKit 数据库、Record Zone 或 CloudKit Schema：
/// - 一个索引文件列出所有同步记录；
/// - 每条城市、日程、提醒和常用组合分别保存为独立文件；
/// - 删除通过墓碑文件传播；
/// - 文件读写全部经过 NSFileCoordinator，冲突按 updatedAt 合并。
@MainActor
final class CloudDataSyncService {
    private static let syncDirectoryName = "OffTimeSync"
    private static let indexFileName = "index.offtime.json"
    private static let entityFilePrefix = "record-"
    private static let manifestDefaultsKey = "cloud_data_sync_manifest_v4"
    private static let baselineDefaultsKey = "cloud_data_sync_baseline_v1"
    private static let identityDefaultsKey = "cloud_data_sync_identity_v1"
    private static let indexSchemaVersion = 1
    private static let uploadPollAttempts = 24
    private static let maximumConcurrentEntityReads = 6
    private static let foregroundFullScanCooldown: TimeInterval = 3
    private static let metadataSelfWriteSuppressionDuration: TimeInterval = 10
    /// 墓碑保留 180 天后再回收；长期离线设备仍可能在该期限后恢复旧记录，
    /// 这是避免索引无限增长与离线容错之间的折中。
    private static let tombstoneRetention: TimeInterval =
        180 * 24 * 60 * 60
    private static let downloadRetryDelays: [Duration] = [
        .seconds(2),
        .seconds(4),
        .seconds(8),
        .seconds(16)
    ]

    private struct Manifest: Codable {
        var entries: [String: ManifestEntry] = [:]
        var indexDirty = false
    }

    private struct ManifestEntry: Codable, Equatable {
        var entityType: CloudDataSyncEntityType
        var entityID: UUID
        var updatedAt: Date
        var fingerprint: String
        var isDeleted: Bool
        var isDirty: Bool
        var logicalVersion: Int64
    }

    private struct SyncSnapshot {
        let recordName: String
        let entityType: CloudDataSyncEntityType
        let entityID: UUID
        let updatedAt: Date
        let payload: Data?
        let fingerprint: String
        let isDeleted: Bool
        let logicalVersion: Int64

        var version: CloudDataSyncVersion {
            CloudDataSyncVersion(
                entityType: entityType,
                entityID: entityID,
                updatedAt: updatedAt,
                fingerprint: fingerprint,
                isDeleted: isDeleted,
                logicalVersion: logicalVersion
            )
        }

        func manifestEntry(isDirty: Bool) -> ManifestEntry {
            ManifestEntry(
                entityType: entityType,
                entityID: entityID,
                updatedAt: updatedAt,
                fingerprint: fingerprint,
                isDeleted: isDeleted,
                isDirty: isDirty,
                logicalVersion: logicalVersion
            )
        }

        func withLogicalVersion(
            _ logicalVersion: Int64
        ) -> SyncSnapshot {
            SyncSnapshot(
                recordName: recordName,
                entityType: entityType,
                entityID: entityID,
                updatedAt: updatedAt,
                payload: payload,
                fingerprint: fingerprint,
                isDeleted: isDeleted,
                logicalVersion: logicalVersion
            )
        }
    }

    private struct RemoteIndex {
        let recordNames: Set<String>
        let fileExists: Bool
        let needsRewrite: Bool
    }

    private struct SyncPlan {
        var localWinners: [SyncSnapshot] = []
        var remoteWinners: [SyncSnapshot] = []
        var manifestUpdates: [String: ManifestEntry] = [:]
        var recordNames: Set<String> = []
    }

    private struct CloudIndexFile: Codable {
        var schemaVersion: Int
        var recordNames: [String]
    }

    private struct CloudEntityFile: Codable {
        var payloadVersion: Int64
        var entityType: CloudDataSyncEntityType
        var entityID: UUID
        var updatedAt: Date
        var isDeleted: Bool
        var payload: Data?
        var logicalVersion: Int64?
    }

    private let modelContainer: ModelContainer
    private let fileManager: FileManager
    private let statusService: CloudSyncStatusService
    private let logger = Logger(
        subsystem: "lt.offtime",
        category: "CloudDataSync"
    )

    private var manifest = Manifest()
    private var localChangeObserver: AnyCancellable?
    private var metadataObservers: [NSObjectProtocol] = []
    private var metadataQuery: NSMetadataQuery?
    private var metadataChangedFileNames: Set<String> = []
    private var metadataChangeGeneration: UInt64 = 0
    private var suppressedMetadataFileUntil: [String: Date] = [:]
    private var localSnapshotCache: [String: SyncSnapshot] = [:]
    private var hasLoadedLocalSnapshotCache = false
    private var pendingLocalChanges: Set<CloudDataSyncRecordReference> = []
    private var needsFullLocalRefresh = true
    private var localChangeGeneration: UInt64 = 0
    private var needsFullRemoteScan = true
    private var fullRemoteScanGeneration: UInt64 = 0
    private var lastFullRemoteScanCompletedAt: Date?
    private var debounceTask: Task<Void, Never>?
    private var syncTask: Task<Void, Never>?
    private var needsAnotherSync = false
    private var forceNextSyncStatusReport = false
    private var downloadRetryAttempt = 0
    private var hasStarted = false
    private var currentOperation = "initialization"

    init(
        modelContainer: ModelContainer,
        fileManager: FileManager = .default,
        statusService: CloudSyncStatusService? = nil,
        resetLocalSyncLedger: Bool = false
    ) {
        self.modelContainer = modelContainer
        self.fileManager = fileManager
        self.statusService = statusService ?? .shared
        if resetLocalSyncLedger {
            manifest = Manifest()
            UserDefaults.standard.removeObject(
                forKey: Self.manifestDefaultsKey
            )
            UserDefaults.standard.removeObject(
                forKey: Self.baselineDefaultsKey
            )
        } else {
            manifest = Self.loadManifest()
        }
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        localChangeObserver = NotificationCenter.default.publisher(
            for: CloudDataSyncInvalidation.didChangeNotification
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] notification in
            self?.handleLocalDataChange(notification)
        }

        startMetadataQuery()
        requestSync()
    }

    private func requestSync(
        forceFullRemoteScan: Bool = false,
        respectsCooldown: Bool = false
    ) {
        if forceFullRemoteScan {
            let completedRecently = lastFullRemoteScanCompletedAt.map {
                Date().timeIntervalSince($0)
                    < Self.foregroundFullScanCooldown
            } ?? false
            if respectsCooldown,
               completedRecently,
               !needsFullRemoteScan {
                return
            }
            if !needsFullRemoteScan {
                fullRemoteScanGeneration &+= 1
                needsFullRemoteScan = true
            }
        }
        needsAnotherSync = true
        startSyncTaskIfNeeded()
    }

    func synchronizeForForeground() async {
        requestSync(
            forceFullRemoteScan: true,
            respectsCooldown: true
        )
        await awaitCurrentSync()
    }

    func synchronizeManually() async {
        forceNextSyncStatusReport = true
        requestSync(
            forceFullRemoteScan: true,
            respectsCooldown: false
        )
        await awaitCurrentSync()
    }

    private func awaitCurrentSync() async {
        await syncTask?.value
        if needsAnotherSync {
            await awaitCurrentSync()
        }
    }

    private func startMetadataQuery() {
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(
            format: "%K BEGINSWITH %@ OR %K == %@",
            NSMetadataItemFSNameKey,
            Self.entityFilePrefix,
            NSMetadataItemFSNameKey,
            Self.indexFileName
        )
        query.notificationBatchingInterval = 1

        let center = NotificationCenter.default
        metadataObservers.append(
            center.addObserver(
                forName: .NSMetadataQueryDidUpdate,
                object: query,
                queue: .main
            ) { [weak self] notification in
                Task { @MainActor in
                    self?.handleMetadataUpdate(notification)
                }
            }
        )
        query.start()
        metadataQuery = query
    }

    private func startSyncTaskIfNeeded() {
        guard syncTask == nil else { return }
        syncTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while self.needsAnotherSync {
                self.needsAnotherSync = false
                await self.performSync()
            }
            self.syncTask = nil
        }
    }

    private func handleLocalDataChange(
        _ notification: Notification
    ) {
        guard let userInfo = notification.userInfo,
              let entityTypeRaw = userInfo[
                  CloudDataSyncInvalidation.entityTypeKey
              ] as? String,
              let entityType = CloudDataSyncEntityType(
                  rawValue: entityTypeRaw
              ),
              let entityIDs = userInfo[
                  CloudDataSyncInvalidation.entityIDsKey
              ] as? [String],
              !entityIDs.isEmpty else {
            needsFullLocalRefresh = true
            localChangeGeneration &+= 1
            scheduleSync(after: .milliseconds(650))
            return
        }

        var didAddChange = false
        for rawID in entityIDs {
            guard let entityID = UUID(uuidString: rawID) else {
                needsFullLocalRefresh = true
                didAddChange = true
                continue
            }
            pendingLocalChanges.insert(
                CloudDataSyncRecordReference(
                    entityType: entityType,
                    entityID: entityID
                )
            )
            didAddChange = true
        }
        if didAddChange {
            localChangeGeneration &+= 1
        }
        scheduleSync(after: .milliseconds(650))
    }

    private func handleMetadataUpdate(
        _ notification: Notification
    ) {
        guard let userInfo = notification.userInfo else {
            metadataChangeGeneration &+= 1
            needsFullRemoteScan = true
            scheduleRemoteFileSync()
            return
        }

        let itemKeys = [
            NSMetadataQueryUpdateAddedItemsKey,
            NSMetadataQueryUpdateChangedItemsKey,
            NSMetadataQueryUpdateRemovedItemsKey
        ]
        var changedNames = Set<String>()
        for key in itemKeys {
            let items = userInfo[key] as? [NSMetadataItem] ?? []
            for item in items {
                if let fileName = item.value(
                    forAttribute: NSMetadataItemFSNameKey
                ) as? String {
                    changedNames.insert(fileName)
                }
            }
        }

        if changedNames.isEmpty {
            metadataChangeGeneration &+= 1
            needsFullRemoteScan = true
            scheduleRemoteFileSync()
            return
        }

        let now = Date()
        suppressedMetadataFileUntil =
            suppressedMetadataFileUntil.filter { $0.value > now }
        changedNames = Set(
            changedNames.filter {
                suppressedMetadataFileUntil[$0] == nil
            }
        )
        guard !changedNames.isEmpty else { return }

        metadataChangeGeneration &+= 1
        metadataChangedFileNames.formUnion(changedNames)
        scheduleRemoteFileSync()
    }

    private func scheduleRemoteFileSync() {
        scheduleSync(after: .milliseconds(1_200))
    }

    private func scheduleSync(after delay: Duration) {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            self?.requestSync()
        }
    }

    private func performSync() async {
        let forceStatusReport = forceNextSyncStatusReport
        forceNextSyncStatusReport = false

        do {
            currentOperation = "reconcileIdentity"
            reconcileCloudIdentity()
            currentOperation = "normalizeLegacyTimestamps"
            try normalizeLegacyTimestampsIfNeeded()
            currentOperation = "readLocalState"
            let refreshedLocalState =
                try refreshLocalSnapshotCacheIfNeeded()
            let localGenerationAtStart = localChangeGeneration
            let initialLocalSnapshots = localSnapshotCache
            try captureLocalDeletions(
                localSnapshots: initialLocalSnapshots
            )

            currentOperation = "resolveContainer"
            let directoryURL = try await resolveSyncDirectory()
            currentOperation = "syncDirectory"
            let didWork = try await performSyncAttempt(
                in: directoryURL,
                hadLocalChangesAtStart: refreshedLocalState,
                localGenerationAtStart: localGenerationAtStart,
                forceStatusReport: forceStatusReport
            )
            downloadRetryAttempt = 0
            if didWork {
                statusService.reportSuccess()
            }
        } catch {
            logger.error(
                "iCloud Documents sync failed at \(self.currentOperation, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            statusService.reportFailure(
                error,
                operation: currentOperation
            )
            if let syncError = error as? CloudDataSyncError {
                switch syncError {
                case .uploadPending:
                    scheduleSync(after: .seconds(3))
                case .downloadPending:
                    let delayIndex = min(
                        downloadRetryAttempt,
                        Self.downloadRetryDelays.count - 1
                    )
                    let delay = Self.downloadRetryDelays[delayIndex]
                    downloadRetryAttempt += 1
                    scheduleSync(after: delay)
                default:
                    break
                }
            }
        }
    }

    private func resolveSyncDirectory() async throws -> URL {
        let containerIdentifier = CloudSyncConfiguration.containerIdentifier
        let containerURL = await Task.detached(priority: .utility) {
            FileManager.default.url(
                forUbiquityContainerIdentifier: containerIdentifier
            )
        }.value
        guard let containerURL else {
            throw CloudDataSyncError.ubiquityContainerUnavailable
        }

        let directoryURL = containerURL
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent(
                Self.syncDirectoryName,
                isDirectory: true
            )
        if !fileManager.fileExists(atPath: directoryURL.path) {
            try fileManager.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true
            )
        }
        return directoryURL
    }

    private func performSyncAttempt(
        in directoryURL: URL,
        hadLocalChangesAtStart: Bool,
        localGenerationAtStart: UInt64,
        forceStatusReport: Bool
    ) async throws -> Bool {
        let fullScanGeneration = fullRemoteScanGeneration
        let performsFullRemoteScan = needsFullRemoteScan
        let changedFileNamesAtStart = metadataChangedFileNames
        let metadataGenerationAtStart = metadataChangeGeneration

        currentOperation = "readIndex"
        let remoteIndex = try await readRemoteIndex(
            in: directoryURL
        )
        pruneExpiredTombstonesOmittedFromRemoteIndex(
            remoteIndex: remoteIndex
        )

        currentOperation = "readLocalState"
        let localSnapshotsForSelection = localSnapshotCache
        let recordNamesToRead = remoteRecordNamesToRead(
            remoteIndex: remoteIndex,
            localSnapshots: localSnapshotsForSelection,
            performsFullScan: performsFullRemoteScan
        )

        let hasDirtyManifest = manifest.indexDirty
            || manifest.entries.values.contains(where: \.isDirty)
        let plannedRecordNames =
            Set(localSnapshotsForSelection.keys)
            .union(
                manifest.entries.compactMap { recordName, entry in
                    entry.isDeleted ? recordName : nil
                }
            )
        let indexDiffersFromManifest =
            remoteIndex.recordNames != Set(manifest.entries.keys)
            || remoteIndex.needsRewrite
            || (!remoteIndex.fileExists
                && !plannedRecordNames.isEmpty)
        let hasLocalChanges =
            hadLocalChangesAtStart
                || localChangeGeneration != localGenerationAtStart
        let hasWork =
            performsFullRemoteScan
                || hasLocalChanges
                || !recordNamesToRead.isEmpty
                || hasDirtyManifest
                || indexDiffersFromManifest
        guard hasWork || forceStatusReport else {
            return false
        }

        statusService.reportSyncing(
            recordNamesToRead.isEmpty ? .preparing : .downloading
        )

        currentOperation = "readEntityFiles"
        let fetchedRemoteSnapshots = try await readRemoteSnapshots(
            recordNames: recordNamesToRead,
            in: directoryURL
        )
        let remoteSnapshots = makeRemoteSnapshotsForPlan(
            remoteIndex: remoteIndex,
            fetchedRemoteSnapshots: fetchedRemoteSnapshots,
            attemptedRecordNames: recordNamesToRead
        )

        currentOperation = "buildSyncPlan"
        statusService.reportSyncing(.merging)
        _ =
            try refreshLocalSnapshotCacheIfNeeded()
        let localSnapshots = localSnapshotCache
        try captureLocalDeletions(
            localSnapshots: localSnapshots
        )
        let plan = makeSyncPlan(
            remoteIndex: remoteIndex,
            remoteSnapshots: remoteSnapshots,
            localSnapshots: localSnapshots
        )

        currentOperation = "applyRemoteFiles"
        try applyRemoteSnapshots(plan.remoteWinners)
        updateLocalSnapshotCache(with: plan)

        currentOperation = "writeEntityFiles"
        if !plan.localWinners.isEmpty
            || hasDirtyManifest
            || indexDiffersFromManifest {
            statusService.reportSyncing(.uploading)
        }
        for snapshot in plan.localWinners {
            try await writeEntityFile(
                for: snapshot,
                in: directoryURL
            )
        }

        currentOperation = "writeIndex"
        let didWriteIndex = try await saveIndexIfNeeded(
            recordNames: plan.recordNames,
            remoteIndex: remoteIndex,
            in: directoryURL
        )

        currentOperation = "persistManifest"
        for (recordName, entry) in plan.manifestUpdates {
            manifest.entries[recordName] = entry
        }
        manifest.indexDirty = manifest.indexDirty || didWriteIndex
        persistManifest()

        currentOperation = "verifyUploads"
        let dirtyRecordNames = manifest.entries
            .filter(\.value.isDirty)
            .map(\.key)
            .sorted()
        var recordsToVerifyUpload = Set<String>()
        var uploadURLs: [URL] = dirtyRecordNames.compactMap {
            recordName -> URL? in
            let url = entityFileURL(
                for: recordName,
                in: directoryURL
            )
            guard fileManager.fileExists(atPath: url.path) else {
                return nil
            }
            _ = recordsToVerifyUpload.insert(recordName)
            return url
        }
        var shouldVerifyIndexUpload = false
        if manifest.indexDirty {
            let indexURL = directoryURL.appendingPathComponent(
                Self.indexFileName
            )
            if fileManager.fileExists(atPath: indexURL.path) {
                uploadURLs.append(indexURL)
                shouldVerifyIndexUpload = true
            }
        }

        if !uploadURLs.isEmpty {
            try await waitForUploads(uploadURLs)
            for recordName in recordsToVerifyUpload {
                manifest.entries[recordName]?.isDirty = false
            }
            if shouldVerifyIndexUpload {
                manifest.indexDirty = false
            }
            persistManifest()
        }

        if performsFullRemoteScan,
           metadataChangeGeneration == metadataGenerationAtStart {
            try await cleanupExpiredTombstones(
                in: directoryURL,
                remoteIndex: remoteIndex,
                currentRecordNames: plan.recordNames
            )
        }

        if metadataChangeGeneration == metadataGenerationAtStart {
            metadataChangedFileNames.subtract(changedFileNamesAtStart)
            metadataChangedFileNames.subtract(
                Set(recordNamesToRead.map(Self.entityFileName))
            )
            metadataChangedFileNames.remove(Self.indexFileName)
        } else {
            needsFullRemoteScan = true
        }
        if performsFullRemoteScan,
           fullRemoteScanGeneration == fullScanGeneration {
            lastFullRemoteScanCompletedAt = Date()
            if metadataChangeGeneration == metadataGenerationAtStart {
                needsFullRemoteScan = false
            }
        }
        return true
    }

    /// 其它设备已完成墓碑回收时，本机旧清单不应再把墓碑写回远端索引。
    private func pruneExpiredTombstonesOmittedFromRemoteIndex(
        remoteIndex: RemoteIndex
    ) {
        let cutoff = Date().addingTimeInterval(
            -Self.tombstoneRetention
        )
        let retiredRecordNames = manifest.entries.compactMap {
            recordName, entry -> String? in
            guard entry.isDeleted,
                  !entry.isDirty,
                  entry.updatedAt <= cutoff,
                  !remoteIndex.recordNames.contains(recordName),
                  localSnapshotCache[recordName] == nil else {
                return nil
            }
            return recordName
        }
        guard !retiredRecordNames.isEmpty else { return }

        for recordName in retiredRecordNames {
            manifest.entries.removeValue(forKey: recordName)
        }
        persistManifest()
    }

    private func cleanupExpiredTombstones(
        in directoryURL: URL,
        remoteIndex: RemoteIndex,
        currentRecordNames: Set<String>
    ) async throws {
        let cutoff = Date().addingTimeInterval(
            -Self.tombstoneRetention
        )
        let retiredRecordNames = manifest.entries.compactMap {
            recordName, entry -> String? in
            guard entry.isDeleted,
                  !entry.isDirty,
                  entry.updatedAt <= cutoff,
                  remoteIndex.recordNames.contains(recordName),
                  currentRecordNames.contains(recordName),
                  localSnapshotCache[recordName] == nil else {
                return nil
            }
            return recordName
        }
        guard !retiredRecordNames.isEmpty else { return }

        currentOperation = "cleanupTombstones"
        statusService.reportSyncing(.uploading)

        // 先移除墓碑文件，再上传不含墓碑的新索引。即使中途中断，索引删除
        // 是提交点，其它设备不会因为只看到残留文件而恢复已删除记录。
        for recordName in retiredRecordNames {
            let url = entityFileURL(
                for: recordName,
                in: directoryURL
            )
            try await CloudDataSyncFileIO.removeCoordinatedItem(
                at: url
            )
            suppressedMetadataFileUntil[url.lastPathComponent] =
                Date().addingTimeInterval(
                    Self.metadataSelfWriteSuppressionDuration
                )
        }

        let remainingRecordNames = currentRecordNames.subtracting(
            retiredRecordNames
        )
        let indexURL = directoryURL.appendingPathComponent(
            Self.indexFileName
        )
        manifest.indexDirty = true
        persistManifest()
        try await writeIndexFile(
            recordNames: remainingRecordNames,
            to: indexURL
        )
        try await waitForUploads([indexURL])
        manifest.indexDirty = false

        for recordName in retiredRecordNames {
            manifest.entries.removeValue(forKey: recordName)
            localSnapshotCache.removeValue(forKey: recordName)
        }
        persistManifest()
    }

    private func remoteRecordNamesToRead(
        remoteIndex: RemoteIndex,
        localSnapshots: [String: SyncSnapshot],
        performsFullScan: Bool
    ) -> Set<String> {
        guard !performsFullScan, !manifest.entries.isEmpty else {
            return remoteIndex.recordNames
        }

        var result = Set<String>()
        for recordName in remoteIndex.recordNames {
            let fileName = Self.entityFileName(for: recordName)
            let manifestEntry = manifest.entries[recordName]
            let localSnapshot = localSnapshots[recordName]

            if metadataChangedFileNames.contains(fileName)
                || manifestEntry == nil
                || manifestEntry?.isDirty == true
                || (
                    localSnapshot != nil
                        && manifestEntry?.fingerprint
                            != localSnapshot?.fingerprint
                ) {
                result.insert(recordName)
            }
        }
        return result
    }

    private func makeRemoteSnapshotsForPlan(
        remoteIndex: RemoteIndex,
        fetchedRemoteSnapshots: [String: SyncSnapshot],
        attemptedRecordNames: Set<String>
    ) -> [String: SyncSnapshot] {
        var snapshots = fetchedRemoteSnapshots
        for recordName in remoteIndex.recordNames
        where !attemptedRecordNames.contains(recordName)
            && snapshots[recordName] == nil {
            guard let entry = manifest.entries[recordName] else {
                continue
            }
            snapshots[recordName] = SyncSnapshot(
                recordName: recordName,
                entityType: entry.entityType,
                entityID: entry.entityID,
                updatedAt: entry.updatedAt,
                payload: nil,
                fingerprint: entry.fingerprint,
                isDeleted: entry.isDeleted,
                logicalVersion: entry.logicalVersion
            )
        }
        return snapshots
    }

    private func readRemoteIndex(
        in directoryURL: URL
    ) async throws -> RemoteIndex {
        let url = directoryURL.appendingPathComponent(
            Self.indexFileName
        )
        let mainExists = fileManager.fileExists(atPath: url.path)
        let conflictURLs = conflictVersionURLs(for: url)
        let candidateURLs = [url] + conflictURLs

        var recordNames = Set<String>()
        var decodedAnyFile = false
        for candidateURL in candidateURLs
        where fileManager.fileExists(atPath: candidateURL.path) {
            let data = try await readCoordinatedData(
                at: candidateURL,
                requireDownloaded: candidateURL == url
            )
            let indexFile = try CloudDataSyncCodec.decode(
                CloudIndexFile.self,
                from: data
            )
            guard indexFile.schemaVersion <= Self.indexSchemaVersion else {
                throw CloudDataSyncError.unsupportedIndexVersion(
                    indexFile.schemaVersion
                )
            }
            recordNames.formUnion(indexFile.recordNames)
            decodedAnyFile = true
        }

        if decodedAnyFile, !conflictURLs.isEmpty {
            return RemoteIndex(
                recordNames: recordNames,
                fileExists: true,
                needsRewrite: true
            )
        }

        return RemoteIndex(
            recordNames: recordNames,
            fileExists: mainExists && decodedAnyFile,
            needsRewrite: false
        )
    }

    private func readRemoteSnapshots(
        recordNames: Set<String>,
        in directoryURL: URL
    ) async throws -> [String: SyncSnapshot] {
        let requests = recordNames.sorted().compactMap {
            recordName -> CloudEntityReadRequest? in
            let url = entityFileURL(
                for: recordName,
                in: directoryURL
            )
            let conflictURLs = conflictVersionURLs(for: url)
            let candidateURLs = [url] + conflictURLs
            guard candidateURLs.contains(where: {
                fileManager.fileExists(atPath: $0.path)
            }) else {
                return nil
            }
            return CloudEntityReadRequest(
                recordName: recordName,
                mainURL: url,
                candidateURLs: candidateURLs
            )
        }
        guard !requests.isEmpty else { return [:] }

        let candidateDataByRecord = try await readEntityCandidateData(
            for: requests
        )

        var snapshots: [String: SyncSnapshot] = [:]
        for request in requests {
            let candidateData = candidateDataByRecord[
                request.recordName
            ] ?? []
            var candidates: [SyncSnapshot] = []
            for data in candidateData {
                candidates.append(
                    try decodeRemoteSnapshot(
                        recordName: request.recordName,
                        data: data
                    )
                )
            }

            guard let winner = preferredSnapshot(in: candidates) else {
                continue
            }
            if request.candidateURLs.count > 1 {
                try await writeEntityFile(
                    for: winner,
                    in: directoryURL
                )
            }
            snapshots[request.recordName] = winner
        }
        return snapshots
    }

    private func readEntityCandidateData(
        for requests: [CloudEntityReadRequest]
    ) async throws -> [String: [Data]] {
        try await withThrowingTaskGroup(
            of: (String, [Data]).self
        ) { group in
            var requestIterator = requests.makeIterator()
            var inFlightCount = 0

            while inFlightCount < Self.maximumConcurrentEntityReads,
                  let request = requestIterator.next() {
                inFlightCount += 1
                group.addTask {
                    (
                        request.recordName,
                        try await CloudDataSyncFileIO
                            .readEntityCandidateData(for: request)
                    )
                }
            }

            var result: [String: [Data]] = [:]
            while let (recordName, data) = try await group.next() {
                result[recordName] = data
                if let request = requestIterator.next() {
                    group.addTask {
                        (
                            request.recordName,
                            try await CloudDataSyncFileIO
                                .readEntityCandidateData(for: request)
                        )
                    }
                }
            }
            return result
        }
    }

    private func decodeRemoteSnapshot(
        recordName: String,
        data: Data
    ) throws -> SyncSnapshot {
        let file = try CloudDataSyncCodec.decode(
            CloudEntityFile.self,
            from: data
        )
        guard file.payloadVersion <= CloudDataSyncCodec.payloadVersion else {
            throw CloudDataSyncError.unsupportedEntityVersion(
                recordName
            )
        }
        let expectedRecordName = CloudDataSyncCodec.recordName(
            entityType: file.entityType,
            entityID: file.entityID
        )
        guard expectedRecordName == recordName else {
            throw CloudDataSyncError.invalidEntityFile(recordName)
        }
        let payload = file.isDeleted ? nil : file.payload
        if !file.isDeleted, payload?.isEmpty != false {
            throw CloudDataSyncError.invalidEntityFile(recordName)
        }
        return makeSnapshot(
            recordName: recordName,
            entityType: file.entityType,
            entityID: file.entityID,
            updatedAt: file.updatedAt,
            payload: payload,
            isDeleted: file.isDeleted,
            logicalVersion: file.logicalVersion ?? 0
        )
    }

    private func preferredSnapshot(
        in candidates: [SyncSnapshot]
    ) -> SyncSnapshot? {
        guard var winner = candidates.first else { return nil }
        for candidate in candidates.dropFirst() {
            switch CloudDataSyncMergeDecision.resolve(
                local: winner.version,
                remote: candidate.version
            ) {
            case .useRemote:
                winner = candidate
            case .useLocal, .identical:
                break
            }
        }
        return winner
    }

    private func readCoordinatedData(
        at url: URL,
        requireDownloaded: Bool
    ) async throws -> Data {
        try await CloudDataSyncFileIO.readCoordinatedData(
            at: url,
            requireDownloaded: requireDownloaded
        )
    }

    private func waitForUploads(_ urls: [URL]) async throws {
        try await CloudDataSyncFileIO.waitForUploads(
            urls,
            pollAttempts: Self.uploadPollAttempts
        )
    }

    private func updateLocalSnapshotCache(with plan: SyncPlan) {
        for snapshot in plan.remoteWinners {
            if snapshot.isDeleted {
                localSnapshotCache.removeValue(
                    forKey: snapshot.recordName
                )
            } else if snapshot.payload != nil {
                localSnapshotCache[snapshot.recordName] = snapshot
            }
        }
        for snapshot in plan.localWinners {
            if snapshot.isDeleted {
                localSnapshotCache.removeValue(
                    forKey: snapshot.recordName
                )
            } else {
                localSnapshotCache[snapshot.recordName] = snapshot
            }
        }
    }

    private func writeEntityFile(
        for snapshot: SyncSnapshot,
        in directoryURL: URL
    ) async throws {
        let file = CloudEntityFile(
            payloadVersion: CloudDataSyncCodec.payloadVersion,
            entityType: snapshot.entityType,
            entityID: snapshot.entityID,
            updatedAt: snapshot.updatedAt,
            isDeleted: snapshot.isDeleted,
            payload: snapshot.payload,
            logicalVersion: snapshot.logicalVersion
        )
        let data = try CloudDataSyncCodec.encode(file)
        let url = entityFileURL(
            for: snapshot.recordName,
            in: directoryURL
        )
        try await writeCoordinatedData(data, to: url)
    }

    private func saveIndexIfNeeded(
        recordNames: Set<String>,
        remoteIndex: RemoteIndex,
        in directoryURL: URL
    ) async throws -> Bool {
        let url = directoryURL.appendingPathComponent(
            Self.indexFileName
        )
        if manifest.indexDirty,
           recordNames.isEmpty,
           !fileManager.fileExists(atPath: url.path) {
            manifest.indexDirty = false
            persistManifest()
        }
        guard recordNames != remoteIndex.recordNames
            || (!remoteIndex.fileExists && !recordNames.isEmpty)
            || remoteIndex.needsRewrite else {
            return false
        }
        try await writeIndexFile(
            recordNames: recordNames,
            to: url
        )
        return true
    }

    private func writeIndexFile(
        recordNames: Set<String>,
        to url: URL
    ) async throws {
        let file = CloudIndexFile(
            schemaVersion: Self.indexSchemaVersion,
            recordNames: recordNames.sorted()
        )
        let data = try CloudDataSyncCodec.encode(file)
        try await writeCoordinatedData(data, to: url)
    }

    private func writeCoordinatedData(
        _ data: Data,
        to url: URL
    ) async throws {
        try await CloudDataSyncFileIO.writeCoordinatedData(
            data,
            to: url
        )
        suppressedMetadataFileUntil[url.lastPathComponent] =
            Date().addingTimeInterval(
                Self.metadataSelfWriteSuppressionDuration
            )
    }

    private func conflictVersionURLs(for url: URL) -> [URL] {
        NSFileVersion.unresolvedConflictVersionsOfItem(at: url)?
            .map(\.url) ?? []
    }

    private func entityFileURL(
        for recordName: String,
        in directoryURL: URL
    ) -> URL {
        directoryURL.appendingPathComponent(
            Self.entityFileName(for: recordName)
        )
    }

    private static func entityFileName(
        for recordName: String
    ) -> String {
        "\(entityFilePrefix)\(recordName).json"
    }

    private func reconcileCloudIdentity() {
        guard let identityToken = fileManager.ubiquityIdentityToken,
              let identityData = try? NSKeyedArchiver.archivedData(
                  withRootObject: identityToken,
                  requiringSecureCoding: false
              ) else {
            return
        }

        let defaults = UserDefaults.standard
        if let previousIdentity = defaults.data(
            forKey: Self.identityDefaultsKey
        ),
        previousIdentity != identityData {
            manifest = Manifest()
            persistManifest()
        }
        defaults.set(identityData, forKey: Self.identityDefaultsKey)
    }

    /// V7 轻量迁移会把旧记录的时间补成迁移当下。首次参与同步前统一改成
    /// 固定的旧时间，避免后升级设备覆盖其它设备已同步的新修改或删除。
    private func normalizeLegacyTimestampsIfNeeded() throws {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.baselineDefaultsKey) else {
            return
        }
        guard manifest.entries.isEmpty else {
            defaults.set(true, forKey: Self.baselineDefaultsKey)
            return
        }

        let context = ModelContext(modelContainer)
        if try CloudDataSyncLegacyMigration
            .normalizeLegacyTimestamps(in: context) {
            try context.save()
        }
        defaults.set(true, forKey: Self.baselineDefaultsKey)
    }

    private func captureLocalDeletions(
        localSnapshots: [String: SyncSnapshot]
    ) throws {
        let now = Date()
        let missingEntries = manifest.entries.filter {
            !$0.value.isDeleted && localSnapshots[$0.key] == nil
        }
        guard !missingEntries.isEmpty else { return }

        for (recordName, entry) in missingEntries {
            let deletionDate = max(
                now,
                entry.updatedAt.addingTimeInterval(0.001)
            )
            manifest.entries[recordName] = ManifestEntry(
                entityType: entry.entityType,
                entityID: entry.entityID,
                updatedAt: deletionDate,
                fingerprint: CloudDataSyncCodec.fingerprint(
                    entityType: entry.entityType,
                    entityID: entry.entityID,
                    updatedAt: deletionDate,
                    isDeleted: true,
                    payload: nil
                ),
                isDeleted: true,
                isDirty: true,
                logicalVersion: entry.logicalVersion &+ 1
            )
        }
        persistManifest()
    }

    private func makeSyncPlan(
        remoteIndex: RemoteIndex,
        remoteSnapshots: [String: SyncSnapshot],
        localSnapshots: [String: SyncSnapshot]
    ) -> SyncPlan {
        var keys = Set(remoteIndex.recordNames)
        keys.formUnion(remoteSnapshots.keys)
        keys.formUnion(localSnapshots.keys)
        keys.formUnion(
            manifest.entries.compactMap { recordName, entry in
                entry.isDeleted ? recordName : nil
            }
        )
        var maxObservedLogical = remoteSnapshots.values
            .map(\.logicalVersion)
            .max() ?? 0
        maxObservedLogical = max(
            maxObservedLogical,
            manifest.entries.values.map(\.logicalVersion).max() ?? 0
        )

        var plan = SyncPlan()
        for recordName in keys.sorted() {
            let rawLocal = localSnapshot(
                for: recordName,
                localSnapshots: localSnapshots
            )
            let local = rawLocal.map {
                adjustedLocalSnapshot(
                    $0,
                    manifestEntry: manifest.entries[recordName],
                    hasRemoteSnapshot: remoteSnapshots[recordName] != nil,
                    maxObservedLogical: &maxObservedLogical
                )
            }
            let remote = remoteSnapshots[recordName]

            switch (local, remote) {
            case (nil, nil):
                continue

            case (let local?, nil):
                plan.localWinners.append(local)
                plan.manifestUpdates[recordName] =
                    local.manifestEntry(isDirty: true)
                plan.recordNames.insert(recordName)

            case (nil, let remote?):
                plan.remoteWinners.append(remote)
                plan.manifestUpdates[recordName] =
                    remote.manifestEntry(isDirty: false)
                plan.recordNames.insert(recordName)

            case (let local?, let remote?):
                plan.recordNames.insert(recordName)
                switch CloudDataSyncMergeDecision.resolve(
                    local: local.version,
                    remote: remote.version
                ) {
                case .useRemote:
                    plan.remoteWinners.append(remote)
                    plan.manifestUpdates[recordName] =
                        remote.manifestEntry(isDirty: false)
                case .useLocal:
                    plan.localWinners.append(local)
                    plan.manifestUpdates[recordName] =
                        local.manifestEntry(isDirty: true)
                case .identical:
                    let wasDirty =
                        manifest.entries[recordName]?.isDirty ?? false
                    plan.manifestUpdates[recordName] =
                        remote.manifestEntry(isDirty: wasDirty)
                }
            }
        }
        return plan
    }

    private func adjustedLocalSnapshot(
        _ snapshot: SyncSnapshot,
        manifestEntry: ManifestEntry?,
        hasRemoteSnapshot: Bool,
        maxObservedLogical: inout Int64
    ) -> SyncSnapshot {
        guard let manifestEntry else {
            guard !hasRemoteSnapshot else {
                if snapshot.updatedAt
                    == CloudDataSyncLegacyMigration.baselineDate {
                    return snapshot.withLogicalVersion(-1)
                }
                return snapshot
            }
            maxObservedLogical &+= 1
            return snapshot.withLogicalVersion(maxObservedLogical)
        }

        if manifestEntry.fingerprint == snapshot.fingerprint,
           manifestEntry.isDeleted == snapshot.isDeleted {
            maxObservedLogical = max(
                maxObservedLogical,
                snapshot.logicalVersion
            )
            return snapshot.withLogicalVersion(
                max(snapshot.logicalVersion, manifestEntry.logicalVersion)
            )
        }

        maxObservedLogical = max(
            maxObservedLogical,
            snapshot.logicalVersion,
            manifestEntry.logicalVersion
        )
        maxObservedLogical &+= 1
        return snapshot.withLogicalVersion(maxObservedLogical)
    }

    private func applyRemoteSnapshots(
        _ snapshots: [SyncSnapshot]
    ) throws {
        guard !snapshots.isEmpty else { return }
        let context = modelContainer.mainContext
        var didChange = false

        do {
            var cities = Dictionary(
                uniqueKeysWithValues: try context.fetch(
                    FetchDescriptor<CityModel>()
                ).map { ($0.id, $0) }
            )
            var meetings = Dictionary(
                uniqueKeysWithValues: try context.fetch(
                    FetchDescriptor<MeetingModel>()
                ).map { ($0.id, $0) }
            )
            var reminders = Dictionary(
                uniqueKeysWithValues: try context.fetch(
                    FetchDescriptor<ReminderModel>()
                ).map { ($0.id, $0) }
            )
            var groups = Dictionary(
                uniqueKeysWithValues: try context.fetch(
                    FetchDescriptor<MeetingParticipantGroupModel>()
                ).map { ($0.id, $0) }
            )

            for snapshot in snapshots where snapshot.isDeleted {
                switch snapshot.entityType {
                case .city:
                    if let model = cities.removeValue(forKey: snapshot.entityID) {
                        context.delete(model)
                        didChange = true
                    }
                case .meeting:
                    if let model = meetings.removeValue(forKey: snapshot.entityID) {
                        context.delete(model)
                        didChange = true
                    }
                case .reminder:
                    if let model = reminders.removeValue(forKey: snapshot.entityID) {
                        context.delete(model)
                        didChange = true
                    }
                case .participantGroup:
                    if let model = groups.removeValue(forKey: snapshot.entityID) {
                        context.delete(model)
                        didChange = true
                    }
                }
            }

            for snapshot in snapshots where !snapshot.isDeleted {
                guard let payload = snapshot.payload else { continue }
                switch snapshot.entityType {
                case .city:
                    let value = try CloudDataSyncCodec.decode(
                        CloudDataSyncCityPayload.self,
                        from: payload
                    )
                    if let model = cities[value.id] {
                        apply(value, to: model)
                    } else {
                        let model = makeModel(from: value)
                        context.insert(model)
                        cities[value.id] = model
                    }
                    didChange = true
                case .meeting:
                    let value = try CloudDataSyncCodec.decode(
                        CloudDataSyncMeetingPayload.self,
                        from: payload
                    )
                    if let model = meetings[value.id] {
                        apply(value, to: model)
                    } else {
                        let model = makeModel(from: value)
                        context.insert(model)
                        meetings[value.id] = model
                    }
                    didChange = true
                case .reminder:
                    let value = try CloudDataSyncCodec.decode(
                        CloudDataSyncReminderPayload.self,
                        from: payload
                    )
                    if let model = reminders[value.id] {
                        apply(value, to: model)
                    } else {
                        let model = makeModel(from: value)
                        context.insert(model)
                        reminders[value.id] = model
                    }
                    didChange = true
                case .participantGroup:
                    let value = try CloudDataSyncCodec.decode(
                        CloudDataSyncGroupPayload.self,
                        from: payload
                    )
                    if let model = groups[value.id] {
                        apply(value, to: model)
                    } else {
                        let model = makeModel(from: value)
                        context.insert(model)
                        groups[value.id] = model
                    }
                    didChange = true
                }
            }

            if didChange {
                try context.save()
                NotificationCenter.default.post(
                    name: .cloudDataDidChange,
                    object: nil
                )
            }
        } catch {
            context.rollback()
            throw error
        }
    }

    private func localSnapshot(
        for recordName: String,
        localSnapshots: [String: SyncSnapshot]
    ) -> SyncSnapshot? {
        if let snapshot = localSnapshots[recordName] {
            return snapshot
        }
        guard let entry = manifest.entries[recordName],
              entry.isDeleted else {
            return nil
        }
        return SyncSnapshot(
            recordName: recordName,
            entityType: entry.entityType,
            entityID: entry.entityID,
            updatedAt: entry.updatedAt,
            payload: nil,
            fingerprint: entry.fingerprint,
            isDeleted: true,
            logicalVersion: entry.logicalVersion
        )
    }

    private func refreshLocalSnapshotCacheIfNeeded() throws -> Bool {
        if needsFullLocalRefresh || !hasLoadedLocalSnapshotCache {
            localSnapshotCache = try loadAllLocalSnapshots()
            hasLoadedLocalSnapshotCache = true
            pendingLocalChanges.removeAll()
            needsFullLocalRefresh = false
            return true
        }
        guard !pendingLocalChanges.isEmpty else { return false }

        let changes = pendingLocalChanges
        pendingLocalChanges.removeAll()
        let context = ModelContext(modelContainer)
        for reference in changes {
            let recordName = CloudDataSyncCodec.recordName(
                entityType: reference.entityType,
                entityID: reference.entityID
            )
            if let snapshot = try loadLocalSnapshot(
                for: reference,
                in: context
            ) {
                localSnapshotCache[recordName] = snapshot
            } else {
                localSnapshotCache.removeValue(forKey: recordName)
            }
        }
        return true
    }

    private func loadLocalSnapshot(
        for reference: CloudDataSyncRecordReference,
        in context: ModelContext
    ) throws -> SyncSnapshot? {
        let entityID = reference.entityID
        switch reference.entityType {
        case .city:
            var descriptor = FetchDescriptor<CityModel>(
                predicate: #Predicate { $0.id == entityID }
            )
            descriptor.fetchLimit = 1
            guard let city = try context.fetch(descriptor).first else {
                return nil
            }
            return try makeLocalSnapshot(for: city)

        case .meeting:
            var descriptor = FetchDescriptor<MeetingModel>(
                predicate: #Predicate { $0.id == entityID }
            )
            descriptor.fetchLimit = 1
            guard let meeting = try context.fetch(descriptor).first,
                  meeting.scheduleSource == .inAppReminder else {
                return nil
            }
            return try makeLocalSnapshot(for: meeting)

        case .reminder:
            var descriptor = FetchDescriptor<ReminderModel>(
                predicate: #Predicate { $0.id == entityID }
            )
            descriptor.fetchLimit = 1
            guard let reminder = try context.fetch(descriptor).first else {
                return nil
            }
            return try makeLocalSnapshot(for: reminder)

        case .participantGroup:
            var descriptor = FetchDescriptor<MeetingParticipantGroupModel>(
                predicate: #Predicate { $0.id == entityID }
            )
            descriptor.fetchLimit = 1
            guard let group = try context.fetch(descriptor).first else {
                return nil
            }
            return try makeLocalSnapshot(for: group)
        }
    }

    private func loadAllLocalSnapshots() throws -> [String: SyncSnapshot] {
        let context = ModelContext(modelContainer)
        var snapshots: [String: SyncSnapshot] = [:]

        for city in try context.fetch(FetchDescriptor<CityModel>()) {
            let snapshot = try makeLocalSnapshot(for: city)
            snapshots[snapshot.recordName] = snapshot
        }
        for meeting in try context.fetch(FetchDescriptor<MeetingModel>())
        where meeting.scheduleSource == .inAppReminder {
            let snapshot = try makeLocalSnapshot(for: meeting)
            snapshots[snapshot.recordName] = snapshot
        }
        for reminder in try context.fetch(
            FetchDescriptor<ReminderModel>()
        ) {
            let snapshot = try makeLocalSnapshot(for: reminder)
            snapshots[snapshot.recordName] = snapshot
        }
        for group in try context.fetch(
            FetchDescriptor<MeetingParticipantGroupModel>()
        ) {
            let snapshot = try makeLocalSnapshot(for: group)
            snapshots[snapshot.recordName] = snapshot
        }
        return snapshots
    }

    private func makeLocalSnapshot(
        for city: CityModel
    ) throws -> SyncSnapshot {
        let payload = CloudDataSyncCityPayload(
            id: city.id,
            cityName: city.cityName,
            cityEn: city.cityEn,
            customName: city.customName,
            timezoneId: city.timezoneId,
            country: city.country,
            sortIndex: city.sortIndex,
            workStartHour: city.workStartHour,
            workEndHour: city.workEndHour,
            localWorkStart: city.localWorkStart,
            localWorkEnd: city.localWorkEnd,
            workStartMinutes: city.workStartMinutes,
            workEndMinutes: city.workEndMinutes,
            localWorkStartMinutes: city.localWorkStartMinutes,
            localWorkEndMinutes: city.localWorkEndMinutes,
            workdayMaskRaw: city.workdayMaskRaw,
            updatedAt: city.updatedAt
        )
        return try makeLocalSnapshot(
            type: .city,
            id: city.id,
            updatedAt: city.updatedAt,
            value: payload
        )
    }

    private func makeLocalSnapshot(
        for meeting: MeetingModel
    ) throws -> SyncSnapshot {
        let payload = CloudDataSyncMeetingPayload(
            id: meeting.id,
            startDate: meeting.startDate,
            durationMinutes: meeting.durationMinutes,
            localTimezoneId: meeting.localTimezoneId,
            participantNames: meeting.participantNames,
            participantEnNames: meeting.participantEnNames,
            participantTimezoneIds: meeting.participantTimezoneIds,
            participantCustomNames: meeting.participantCustomNames,
            participantLocalFlags: meeting.participantLocalFlags,
            createdAt: meeting.createdAt,
            title: meeting.title,
            notes: meeting.notes,
            reminderLeadTimeMinutes: meeting.reminderLeadTimeMinutes,
            scheduleSourceRaw: meeting.scheduleSourceRaw,
            recurrenceFrequencyRaw: meeting.recurrenceFrequencyRaw,
            recurrenceAnchorTimezoneId: meeting.recurrenceAnchorTimezoneId,
            recurrenceEndDate: meeting.recurrenceEndDate,
            updatedAt: meeting.updatedAt
        )
        return try makeLocalSnapshot(
            type: .meeting,
            id: meeting.id,
            updatedAt: meeting.updatedAt,
            value: payload
        )
    }

    private func makeLocalSnapshot(
        for reminder: ReminderModel
    ) throws -> SyncSnapshot {
        let payload = CloudDataSyncReminderPayload(
            id: reminder.id,
            cityID: reminder.cityID,
            cityName: reminder.cityName,
            timezoneId: reminder.timezoneId,
            hour: reminder.hour,
            minute: reminder.minute,
            weekdaysOnly: reminder.weekdaysOnly,
            weekdayPolicyRaw: reminder.weekdayPolicyRaw,
            targetTimezoneId: reminder.targetTimezoneId,
            targetHour: reminder.targetHour,
            targetMinute: reminder.targetMinute,
            isPaused: reminder.isPaused,
            triggerCityName: reminder.triggerCityName,
            triggerCityEn: reminder.triggerCityEn,
            createdAt: reminder.createdAt,
            updatedAt: reminder.updatedAt
        )
        return try makeLocalSnapshot(
            type: .reminder,
            id: reminder.id,
            updatedAt: reminder.updatedAt,
            value: payload
        )
    }

    private func makeLocalSnapshot(
        for group: MeetingParticipantGroupModel
    ) throws -> SyncSnapshot {
        let payload = CloudDataSyncGroupPayload(
            id: group.id,
            name: group.name,
            memberIDs: group.memberIDs,
            sortIndex: group.sortIndex,
            createdAt: group.createdAt,
            updatedAt: group.updatedAt
        )
        return try makeLocalSnapshot(
            type: .participantGroup,
            id: group.id,
            updatedAt: group.updatedAt,
            value: payload
        )
    }

    private func makeLocalSnapshot<T: Encodable>(
        type: CloudDataSyncEntityType,
        id: UUID,
        updatedAt: Date,
        value: T
    ) throws -> SyncSnapshot {
        let payload = try CloudDataSyncCodec.encode(value)
        let recordName = CloudDataSyncCodec.recordName(
            entityType: type,
            entityID: id
        )
        return makeSnapshot(
            recordName: recordName,
            entityType: type,
            entityID: id,
            updatedAt: updatedAt,
            payload: payload,
            isDeleted: false,
            logicalVersion:
                manifest.entries[recordName]?.logicalVersion ?? 0
        )
    }

    private func makeSnapshot(
        recordName: String,
        entityType: CloudDataSyncEntityType,
        entityID: UUID,
        updatedAt: Date,
        payload: Data?,
        isDeleted: Bool,
        logicalVersion: Int64
    ) -> SyncSnapshot {
        SyncSnapshot(
            recordName: recordName,
            entityType: entityType,
            entityID: entityID,
            updatedAt: updatedAt,
            payload: payload,
            fingerprint: CloudDataSyncCodec.fingerprint(
                entityType: entityType,
                entityID: entityID,
                updatedAt: updatedAt,
                isDeleted: isDeleted,
                payload: payload
            ),
            isDeleted: isDeleted,
            logicalVersion: logicalVersion
        )
    }

    private func makeModel(
        from value: CloudDataSyncCityPayload
    ) -> CityModel {
        CityModel(
            id: value.id,
            cityName: value.cityName,
            cityEn: value.cityEn,
            customName: value.customName,
            timezoneId: value.timezoneId,
            country: value.country,
            sortIndex: value.sortIndex,
            workStartHour: value.workStartHour,
            workEndHour: value.workEndHour,
            localWorkStart: value.localWorkStart,
            localWorkEnd: value.localWorkEnd,
            workStartMinutes: value.workStartMinutes,
            workEndMinutes: value.workEndMinutes,
            localWorkStartMinutes: value.localWorkStartMinutes,
            localWorkEndMinutes: value.localWorkEndMinutes,
            workdayMaskRaw: value.workdayMaskRaw,
            updatedAt: value.updatedAt
        )
    }

    private func apply(
        _ value: CloudDataSyncCityPayload,
        to model: CityModel
    ) {
        model.cityName = value.cityName
        model.cityEn = value.cityEn
        model.customName = CityDisplay.normalizedCustomName(value.customName)
        model.timezoneId = value.timezoneId
        model.country = value.country
        model.sortIndex = value.sortIndex
        model.workStartHour = value.workStartHour
        model.workEndHour = value.workEndHour
        model.localWorkStart = value.localWorkStart
        model.localWorkEnd = value.localWorkEnd
        model.workStartMinutes = value.workStartMinutes
        model.workEndMinutes = value.workEndMinutes
        model.localWorkStartMinutes = value.localWorkStartMinutes
        model.localWorkEndMinutes = value.localWorkEndMinutes
        model.workdayMaskRaw = value.workdayMaskRaw
        model.updatedAt = value.updatedAt
    }

    private func makeModel(
        from value: CloudDataSyncMeetingPayload
    ) -> MeetingModel {
        let recurrence = makeRecurrence(
            frequencyRaw: value.recurrenceFrequencyRaw,
            anchorTimezoneId: value.recurrenceAnchorTimezoneId,
            endDate: value.recurrenceEndDate,
            fallbackTimezoneId: value.localTimezoneId
        )
        return MeetingModel(
            id: value.id,
            startDate: value.startDate,
            durationMinutes: value.durationMinutes,
            localTimezoneId: value.localTimezoneId,
            participantNames: value.participantNames,
            participantEnNames: value.participantEnNames,
            participantTimezoneIds: value.participantTimezoneIds,
            participantCustomNames: value.participantCustomNames,
            participantLocalFlags: value.participantLocalFlags,
            createdAt: value.createdAt,
            title: value.title,
            notes: value.notes,
            reminderLeadTimeMinutes: value.reminderLeadTimeMinutes,
            scheduleSource: value.scheduleSourceRaw.flatMap(
                MeetingScheduleSource.init(rawValue:)
            ) ?? .inAppReminder,
            recurrence: recurrence,
            updatedAt: value.updatedAt
        )
    }

    private func apply(
        _ value: CloudDataSyncMeetingPayload,
        to model: MeetingModel
    ) {
        model.startDate = value.startDate
        model.durationMinutes = value.durationMinutes
        model.localTimezoneId = value.localTimezoneId
        model.participantNames = value.participantNames
        model.participantEnNames = value.participantEnNames
        model.participantTimezoneIds = value.participantTimezoneIds
        model.participantCustomNames = value.participantCustomNames
        model.participantLocalFlags = value.participantLocalFlags
        model.createdAt = value.createdAt
        model.title = value.title
        model.notes = value.notes
        model.reminderLeadTimeMinutes = value.reminderLeadTimeMinutes
        model.scheduleSourceRaw = value.scheduleSourceRaw
        model.notificationIdentifier = nil
        model.calendarIntegrationKey = nil
        model.recurrence = makeRecurrence(
            frequencyRaw: value.recurrenceFrequencyRaw,
            anchorTimezoneId: value.recurrenceAnchorTimezoneId,
            endDate: value.recurrenceEndDate,
            fallbackTimezoneId: value.localTimezoneId
        )
        model.updatedAt = value.updatedAt
    }

    private func makeRecurrence(
        frequencyRaw: String?,
        anchorTimezoneId: String?,
        endDate: Date?,
        fallbackTimezoneId: String
    ) -> MeetingRecurrence? {
        guard let frequencyRaw,
              let frequency = MeetingRecurrenceFrequency(
                  rawValue: frequencyRaw
              ),
              frequency != .none else {
            return nil
        }
        return MeetingRecurrence(
            frequency: frequency,
            anchorTimezoneId: anchorTimezoneId ?? fallbackTimezoneId,
            endDate: endDate
        )
    }

    private func makeModel(
        from value: CloudDataSyncReminderPayload
    ) -> ReminderModel {
        ReminderModel(
            id: value.id,
            cityID: value.cityID,
            cityName: value.cityName,
            timezoneId: value.timezoneId,
            hour: value.hour,
            minute: value.minute,
            weekdayPolicy: value.weekdayPolicyRaw.flatMap(
                CityReminderWeekdayPolicy.init(rawValue:)
            ) ?? CityReminderWeekdayPolicy(
                legacyWeekdaysOnly: value.weekdaysOnly
            ),
            targetTimezoneId: value.targetTimezoneId,
            targetHour: value.targetHour,
            targetMinute: value.targetMinute,
            isPaused: value.isPaused,
            triggerCityName: value.triggerCityName,
            triggerCityEn: value.triggerCityEn,
            createdAt: value.createdAt,
            updatedAt: value.updatedAt
        )
    }

    private func apply(
        _ value: CloudDataSyncReminderPayload,
        to model: ReminderModel
    ) {
        model.cityID = value.cityID
        model.cityName = value.cityName
        model.timezoneId = value.timezoneId
        model.hour = value.hour
        model.minute = value.minute
        model.weekdaysOnly = value.weekdaysOnly
        model.weekdayPolicyRaw = value.weekdayPolicyRaw
        model.targetTimezoneId = value.targetTimezoneId
        model.targetHour = value.targetHour
        model.targetMinute = value.targetMinute
        model.isPaused = value.isPaused
        model.triggerCityName = value.triggerCityName
        model.triggerCityEn = value.triggerCityEn
        model.createdAt = value.createdAt
        model.updatedAt = value.updatedAt
    }

    private func makeModel(
        from value: CloudDataSyncGroupPayload
    ) -> MeetingParticipantGroupModel {
        MeetingParticipantGroupModel(
            id: value.id,
            name: value.name,
            memberIDs: value.memberIDs,
            sortIndex: value.sortIndex,
            createdAt: value.createdAt,
            updatedAt: value.updatedAt
        )
    }

    private func apply(
        _ value: CloudDataSyncGroupPayload,
        to model: MeetingParticipantGroupModel
    ) {
        model.name = value.name
        model.memberIDs = value.memberIDs
        model.sortIndex = value.sortIndex
        model.createdAt = value.createdAt
        model.updatedAt = value.updatedAt
    }

    private func persistManifest() {
        do {
            let data = try JSONEncoder().encode(manifest)
            UserDefaults.standard.set(
                data,
                forKey: Self.manifestDefaultsKey
            )
        } catch {
            logger.error(
                "Failed to persist sync manifest: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private static func loadManifest() -> Manifest {
        guard let data = UserDefaults.standard.data(
            forKey: manifestDefaultsKey
        ),
        let manifest = try? JSONDecoder().decode(
            Manifest.self,
            from: data
        ) else {
            return Manifest()
        }
        return manifest
    }
}

enum CloudDataSyncError: LocalizedError {
    case ubiquityContainerUnavailable
    case downloadPending(String)
    case uploadPending(String)
    case unreadableFile(String)
    case invalidEntityFile(String)
    case unsupportedIndexVersion(Int)
    case unsupportedEntityVersion(String)

    var errorDescription: String? {
        switch self {
        case .ubiquityContainerUnavailable:
            return "iCloud Drive container is unavailable"
        case .downloadPending(let fileName):
            return "iCloud file download is still pending: \(fileName)"
        case .uploadPending(let fileName):
            return "iCloud file upload is still pending: \(fileName)"
        case .unreadableFile(let fileName):
            return "Unable to read iCloud file: \(fileName)"
        case .invalidEntityFile(let fileName):
            return "Invalid iCloud sync record file: \(fileName)"
        case .unsupportedIndexVersion(let version):
            return "Unsupported iCloud sync index version: \(version)"
        case .unsupportedEntityVersion(let fileName):
            return "Unsupported iCloud sync record version: \(fileName)"
        }
    }
}

/// 文件协调和磁盘 I/O 不放在 MainActor 上，避免同步大量记录时阻塞界面。
private nonisolated enum CloudDataSyncFileIO {
    static func readEntityCandidateData(
        for request: CloudEntityReadRequest
    ) async throws -> [Data] {
        var result: [Data] = []
        let fileManager = FileManager.default
        for candidateURL in request.candidateURLs
        where fileManager.fileExists(atPath: candidateURL.path) {
            result.append(
                try await readCoordinatedData(
                    at: candidateURL,
                    requireDownloaded: candidateURL == request.mainURL
                )
            )
        }
        return result
    }

    static func waitForUploads(
        _ urls: [URL],
        pollAttempts: Int
    ) async throws {
        guard !urls.isEmpty else { return }

        for attempt in 0..<pollAttempts {
            if try await containsPendingUpload(
                in: urls
            ) == false {
                return
            }
            if attempt < pollAttempts - 1 {
                try await Task.sleep(for: .milliseconds(250))
            }
        }
        throw CloudDataSyncError.uploadPending(
            urls[0].lastPathComponent
        )
    }

    private static func containsPendingUpload(
        in urls: [URL]
    ) async throws -> Bool {
        try await withThrowingTaskGroup(of: Bool.self) { group in
            var iterator = urls.makeIterator()
            var inFlightCount = 0
            while inFlightCount < 8,
                  let url = iterator.next() {
                inFlightCount += 1
                group.addTask {
                    try uploadIsPending(for: url)
                }
            }

            var hasPendingUpload = false
            while let isPending = try await group.next() {
                if isPending {
                    hasPendingUpload = true
                }
                if let url = iterator.next() {
                    group.addTask {
                        try uploadIsPending(for: url)
                    }
                }
            }
            return hasPendingUpload
        }
    }

    private static func uploadIsPending(
        for url: URL
    ) throws -> Bool {
        let keys: Set<URLResourceKey> = [
            .isUbiquitousItemKey,
            .ubiquitousItemIsUploadedKey,
            .ubiquitousItemUploadingErrorKey
        ]
        let values = try url.resourceValues(forKeys: keys)
        if let uploadError = values.ubiquitousItemUploadingError {
            throw uploadError
        }
        guard values.isUbiquitousItem == true else {
            return false
        }
        return values.ubiquitousItemIsUploaded != true
    }

    static func readCoordinatedData(
        at url: URL,
        requireDownloaded: Bool
    ) async throws -> Data {
        if requireDownloaded {
            try await ensureDownloaded(url)
        }

        var coordinationError: NSError?
        var readError: Error?
        var data: Data?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(
            readingItemAt: url,
            options: [],
            error: &coordinationError
        ) { coordinatedURL in
            do {
                data = try Data(contentsOf: coordinatedURL)
            } catch {
                readError = error
            }
        }
        if let coordinationError {
            throw coordinationError
        }
        if let readError {
            throw readError
        }
        guard let data else {
            throw CloudDataSyncError.unreadableFile(
                url.lastPathComponent
            )
        }
        return data
    }

    static func writeCoordinatedData(
        _ data: Data,
        to url: URL
    ) async throws {
        let fileManager = FileManager.default
        let options: NSFileCoordinator.WritingOptions =
            fileManager.fileExists(atPath: url.path)
                ? .forReplacing
                : []
        let conflictVersions = NSFileVersion
            .unresolvedConflictVersionsOfItem(at: url)
        var coordinationError: NSError?
        var writeError: Error?

        let coordinator = NSFileCoordinator()
        coordinator.coordinate(
            writingItemAt: url,
            options: options,
            error: &coordinationError
        ) { coordinatedURL in
            do {
                try data.write(
                    to: coordinatedURL,
                    options: .atomic
                )
                for version in conflictVersions ?? [] {
                    version.isResolved = true
                }
                _ = try? NSFileVersion.removeOtherVersionsOfItem(
                    at: coordinatedURL
                )
            } catch {
                writeError = error
            }
        }
        if let coordinationError {
            throw coordinationError
        }
        if let writeError {
            throw writeError
        }
    }

    static func removeCoordinatedItem(
        at url: URL
    ) async throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else {
            return
        }

        var coordinationError: NSError?
        var removeError: Error?
        let conflictVersions = NSFileVersion
            .unresolvedConflictVersionsOfItem(at: url)
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(
            writingItemAt: url,
            options: .forDeleting,
            error: &coordinationError
        ) { coordinatedURL in
            do {
                try fileManager.removeItem(at: coordinatedURL)
                for version in conflictVersions ?? [] {
                    try? version.remove()
                }
            } catch {
                removeError = error
            }
        }
        if let coordinationError {
            throw coordinationError
        }
        if let removeError {
            throw removeError
        }
    }

    private static func ensureDownloaded(
        _ url: URL
    ) async throws {
        let keys: Set<URLResourceKey> = [
            .isUbiquitousItemKey,
            .ubiquitousItemDownloadingStatusKey
        ]
        let values = try? url.resourceValues(forKeys: keys)
        guard values?.isUbiquitousItem == true else { return }
        if values?.ubiquitousItemDownloadingStatus == .current
            || values?.ubiquitousItemDownloadingStatus == .downloaded {
            return
        }

        try? FileManager.default.startDownloadingUbiquitousItem(
            at: url
        )
        for _ in 0..<24 {
            if Task.isCancelled {
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(250))
            let updatedValues = try? url.resourceValues(forKeys: keys)
            if updatedValues?.ubiquitousItemDownloadingStatus == .current
                || updatedValues?.ubiquitousItemDownloadingStatus == .downloaded {
                return
            }
        }
        throw CloudDataSyncError.downloadPending(
            url.lastPathComponent
        )
    }
}
