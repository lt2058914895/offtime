import Foundation
import SwiftData

nonisolated enum MeetingParticipantGroupError: Error, Equatable, Sendable {
    case invalidName
    case duplicateName
    case insufficientMembers
    case invalidMembers
    case freeLimitReached
    case notFound
    case invalidOrder
    case databaseError(String)
    case storeUnavailable
}

/// 常用组合数据的串行写入口。名称、成员、额度和排序校验都在同一个事务中完成；
/// 删除城市时的成员清理由 CityRepository 在同一 SwiftData 事务内处理。
@ModelActor
actor MeetingParticipantGroupRepository {
    private var revision: UInt64 = 0

    func loadSnapshot() throws -> MeetingParticipantGroupBatch {
        let context = ModelContext(modelContainer)
        do {
            let groups = try fetchGroups(in: context)
            revision &+= 1
            return makeBatch(from: groups)
        } catch {
            context.rollback()
            throw Self.map(error)
        }
    }

    @discardableResult
    func create(
        name: String,
        memberIDs: [String],
        isProUnlocked: Bool
    ) async throws -> MeetingParticipantGroupBatch {
        let context = ModelContext(modelContainer)
        do {
            let groups = try fetchGroups(in: context)
            if !isProUnlocked,
               groups.count >= MeetingParticipantGroupRules.freeGroupLimit {
                throw MeetingParticipantGroupError.freeLimitReached
            }
            let validatedName = try validatedName(
                name,
                excluding: nil,
                groups: groups
            )
            let validatedMemberIDs = try validatedMemberIDs(
                memberIDs,
                in: context
            )
            let nextSortIndex = (groups.map(\.sortIndex).max() ?? -1) + 1
            let group = MeetingParticipantGroupModel(
                name: validatedName,
                memberIDs: validatedMemberIDs,
                sortIndex: nextSortIndex
            )
            context.insert(group)
            try commit(context)
            CloudDataSyncInvalidation.post(
                .participantGroup,
                ids: [group.id]
            )
            revision &+= 1
            return makeBatch(from: groups + [group])
        } catch {
            context.rollback()
            throw Self.map(error)
        }
    }

    @discardableResult
    func rename(
        id: UUID,
        name: String
    ) async throws -> MeetingParticipantGroupBatch {
        let context = ModelContext(modelContainer)
        do {
            let groups = try fetchGroups(in: context)
            guard let group = groups.first(where: { $0.id == id }) else {
                throw MeetingParticipantGroupError.notFound
            }
            let validatedName = try validatedName(
                name,
                excluding: id,
                groups: groups
            )
            guard group.name != validatedName else {
                return makeBatch(from: groups)
            }

            group.name = validatedName
            group.updatedAt = Date()
            try commit(context)
            CloudDataSyncInvalidation.post(
                .participantGroup,
                ids: [group.id]
            )
            revision &+= 1
            return makeBatch(from: groups)
        } catch {
            context.rollback()
            throw Self.map(error)
        }
    }

    @discardableResult
    func updateMembers(
        id: UUID,
        memberIDs: [String]
    ) async throws -> MeetingParticipantGroupBatch {
        let context = ModelContext(modelContainer)
        do {
            let groups = try fetchGroups(in: context)
            guard let group = groups.first(where: { $0.id == id }) else {
                throw MeetingParticipantGroupError.notFound
            }
            let validatedMemberIDs = try validatedMemberIDs(
                memberIDs,
                in: context
            )
            guard group.memberIDs != validatedMemberIDs else {
                return makeBatch(from: groups)
            }

            group.memberIDs = validatedMemberIDs
            group.updatedAt = Date()
            try commit(context)
            CloudDataSyncInvalidation.post(
                .participantGroup,
                ids: [group.id]
            )
            revision &+= 1
            return makeBatch(from: groups)
        } catch {
            context.rollback()
            throw Self.map(error)
        }
    }

    @discardableResult
    func delete(id: UUID) async throws -> MeetingParticipantGroupBatch {
        let context = ModelContext(modelContainer)
        do {
            let groups = try fetchGroups(in: context)
            guard let group = groups.first(where: { $0.id == id }) else {
                throw MeetingParticipantGroupError.notFound
            }

            context.delete(group)
            let remainingGroups = groups.filter { $0.id != id }
            let now = Date()
            for (index, remainingGroup) in remainingGroups.enumerated() {
                remainingGroup.sortIndex = index
                remainingGroup.updatedAt = now
            }
            try commit(context)
            CloudDataSyncInvalidation.post(
                .participantGroup,
                ids: [group.id] + remainingGroups.map(\.id)
            )
            revision &+= 1
            return makeBatch(from: remainingGroups)
        } catch {
            context.rollback()
            throw Self.map(error)
        }
    }

    @discardableResult
    func reorder(
        orderedIDs: [UUID]
    ) async throws -> MeetingParticipantGroupBatch {
        let context = ModelContext(modelContainer)
        do {
            let groups = try fetchGroups(in: context)
            let existingIDs = Set(groups.map(\.id))
            guard orderedIDs.count == existingIDs.count,
                  Set(orderedIDs) == existingIDs else {
                throw MeetingParticipantGroupError.invalidOrder
            }
            guard groups.map(\.id) != orderedIDs else {
                return makeBatch(from: groups)
            }

            let byID = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
            let now = Date()
            var orderedGroups: [MeetingParticipantGroupModel] = []
            orderedGroups.reserveCapacity(orderedIDs.count)
            for (index, id) in orderedIDs.enumerated() {
                guard let group = byID[id] else {
                    throw MeetingParticipantGroupError.notFound
                }
                group.sortIndex = index
                group.updatedAt = now
                orderedGroups.append(group)
            }
            try commit(context)
            CloudDataSyncInvalidation.post(
                .participantGroup,
                ids: orderedIDs
            )
            revision &+= 1
            return makeBatch(from: orderedGroups)
        } catch {
            context.rollback()
            throw Self.map(error)
        }
    }

    private func fetchGroups(
        in context: ModelContext
    ) throws -> [MeetingParticipantGroupModel] {
        let groups = try context.fetch(
            FetchDescriptor<MeetingParticipantGroupModel>()
        )
        return groups.sorted(by: Self.sortGroups)
    }

    private func fetchCityIDs(in context: ModelContext) throws -> Set<String> {
        let cities = try context.fetch(FetchDescriptor<CityModel>())
        return Set(cities.map { $0.id.uuidString })
    }

    private func validatedName(
        _ name: String,
        excluding excludedID: UUID?,
        groups: [MeetingParticipantGroupModel]
    ) throws -> String {
        guard let normalizedName = MeetingParticipantGroupRules.normalizedName(name) else {
            throw MeetingParticipantGroupError.invalidName
        }
        let hasDuplicate = groups.contains { group in
            guard group.id != excludedID else { return false }
            return MeetingParticipantGroupRules.namesAreEqual(
                group.name,
                normalizedName
            )
        }
        guard !hasDuplicate else {
            throw MeetingParticipantGroupError.duplicateName
        }
        return normalizedName
    }

    private func validatedMemberIDs(
        _ memberIDs: [String],
        in context: ModelContext
    ) throws -> [String] {
        let uniqueMemberIDs = MeetingParticipantGroupRules.normalizedMemberIDs(
            memberIDs
        )
        guard uniqueMemberIDs.count >= MeetingParticipantGroupRules.minimumMemberCount else {
            throw MeetingParticipantGroupError.insufficientMembers
        }

        let cityIDs = try fetchCityIDs(in: context)
        let hasInvalidMember = uniqueMemberIDs.contains { memberID in
            memberID != MeetingParticipantGroupRules.localMemberID
                && !cityIDs.contains(memberID)
        }
        guard !hasInvalidMember else {
            throw MeetingParticipantGroupError.invalidMembers
        }
        return uniqueMemberIDs
    }

    private func commit(_ context: ModelContext) throws {
        try context.save()
    }

    private func makeBatch(
        from groups: [MeetingParticipantGroupModel]
    ) -> MeetingParticipantGroupBatch {
        MeetingParticipantGroupBatch(
            groups: groups
                .sorted(by: Self.sortGroups)
                .map(MeetingParticipantGroupSnapshot.init(group:)),
            revision: revision
        )
    }

    private static func sortGroups(
        _ lhs: MeetingParticipantGroupModel,
        _ rhs: MeetingParticipantGroupModel
    ) -> Bool {
        if lhs.sortIndex == rhs.sortIndex {
            return lhs.id.uuidString < rhs.id.uuidString
        }
        return lhs.sortIndex < rhs.sortIndex
    }

    private static func map(_ error: Error) -> MeetingParticipantGroupError {
        if let groupError = error as? MeetingParticipantGroupError {
            return groupError
        }
        return .databaseError(error.localizedDescription)
    }
}
