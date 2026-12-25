import Combine
import Foundation

/// 常用组合的数据入口。UI 只读取已提交快照，写操作在仓储 actor 内串行完成。
@MainActor
final class MeetingParticipantGroupCoordinator: ObservableObject {
    @Published private(set) var groups: [MeetingParticipantGroupSnapshot] = []
    @Published private(set) var revision: UInt64 = 0
    @Published private(set) var isLoading = false

    private var repository: MeetingParticipantGroupRepository?
    private var refreshOperation: RefreshOperation?
    private var refreshGeneration: UInt64 = 0
    private var activeRefreshCount = 0
    private var hasLoaded = false

    func configure(repository: MeetingParticipantGroupRepository?) {
        self.repository = repository
        refreshOperation?.task.cancel()
        refreshOperation = nil
        refreshGeneration &+= 1
        activeRefreshCount = 0
        hasLoaded = false
        revision = 0
        groups = []
        isLoading = false
    }

    func loadIfNeeded() async throws {
        if let operation = refreshOperation {
            let batch = try await operation.task.value
            guard operation.generation == refreshGeneration else { return }
            apply(batch)
            return
        }
        guard !hasLoaded else { return }
        try await refresh()
    }

    func refresh() async throws {
        let repository = try requireRepository()
        refreshGeneration &+= 1
        let generation = refreshGeneration
        activeRefreshCount += 1
        isLoading = true
        let task = Task {
            try await repository.loadSnapshot()
        }
        refreshOperation = RefreshOperation(
            generation: generation,
            task: task
        )
        defer {
            activeRefreshCount = max(activeRefreshCount - 1, 0)
            if refreshOperation?.generation == generation {
                refreshOperation = nil
            }
            isLoading = activeRefreshCount > 0
        }

        let batch = try await task.value
        guard generation == refreshGeneration else { return }
        apply(batch)
    }

    @discardableResult
    func create(
        name: String,
        memberIDs: [String],
        isProUnlocked: Bool
    ) async throws -> MeetingParticipantGroupBatch {
        let repository = try requireRepository()
        let batch = try await repository.create(
            name: name,
            memberIDs: memberIDs,
            isProUnlocked: isProUnlocked
        )
        apply(batch)
        return batch
    }

    @discardableResult
    func rename(
        id: UUID,
        name: String
    ) async throws -> MeetingParticipantGroupBatch {
        let repository = try requireRepository()
        let batch = try await repository.rename(id: id, name: name)
        apply(batch)
        return batch
    }

    @discardableResult
    func updateMembers(
        id: UUID,
        memberIDs: [String]
    ) async throws -> MeetingParticipantGroupBatch {
        let repository = try requireRepository()
        let batch = try await repository.updateMembers(
            id: id,
            memberIDs: memberIDs
        )
        apply(batch)
        return batch
    }

    @discardableResult
    func delete(id: UUID) async throws -> MeetingParticipantGroupBatch {
        let repository = try requireRepository()
        let batch = try await repository.delete(id: id)
        apply(batch)
        return batch
    }

    @discardableResult
    func reorder(
        orderedIDs: [UUID]
    ) async throws -> MeetingParticipantGroupBatch {
        let repository = try requireRepository()
        let batch = try await repository.reorder(orderedIDs: orderedIDs)
        apply(batch)
        return batch
    }

    private func apply(_ batch: MeetingParticipantGroupBatch) {
        guard batch.revision >= revision else { return }
        revision = batch.revision
        groups = batch.groups
        hasLoaded = true
    }

    private func requireRepository() throws -> MeetingParticipantGroupRepository {
        guard let repository else {
            throw MeetingParticipantGroupError.storeUnavailable
        }
        return repository
    }
}

private struct RefreshOperation {
    let generation: UInt64
    let task: Task<MeetingParticipantGroupBatch, Error>
}
