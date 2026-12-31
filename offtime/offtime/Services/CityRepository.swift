import Foundation
import SwiftData

nonisolated struct CitySnapshotBatch: Sendable, Equatable {
    let cities: [CityRecordSnapshot]
    let revision: UInt64
}

/// 城市数据的串行写入口。每轮操作创建独立 ModelContext，确保能读取最新持久化结果，
/// 删除城市时会与常用组合的成员清理在同一事务中提交。
@ModelActor
actor CityRepository {
    private var revision: UInt64 = 0

    func loadSnapshot() throws -> CitySnapshotBatch {
        let context = ModelContext(modelContainer)
        do {
            let cities = try fetchCities(in: context)
            let migratedIDs = migrateLegacyFieldsIfNeeded(in: cities)
            if !migratedIDs.isEmpty {
                try commit(context)
                CloudDataSyncInvalidation.post(
                    .city,
                    ids: migratedIDs
                )
            }
            return makeBatch(from: cities)
        } catch {
            context.rollback()
            throw Self.map(error)
        }
    }

    @discardableResult
    func addCity(
        cityName: String,
        cityEn: String,
        timezoneId: String,
        country: String,
        customName: String? = nil,
        workdays: Workweek? = nil
    ) async throws -> CitySnapshotBatch {
        let context = ModelContext(modelContainer)
        do {
            let resolvedWorkdays = workdays ?? CityService.defaultWorkdays(
                cityEn: cityEn,
                timezoneId: timezoneId
            )
            guard Workweek.isValidStoredRawValue(resolvedWorkdays.rawValue) else {
                throw CityError.invalidWorkweek
            }

            let cities = try fetchCities(in: context)
            let nextSortIndex = (cities.map(\.sortIndex).max() ?? -1) + 1
            let city = CityModel(
                cityName: cityName,
                cityEn: cityEn,
                customName: customName,
                timezoneId: timezoneId,
                country: country,
                sortIndex: nextSortIndex,
                workdayMaskRaw: resolvedWorkdays.rawValue
            )
            context.insert(city)
            try commit(context)
            CloudDataSyncInvalidation.post(.city, ids: [city.id])
            revision &+= 1
            return makeBatch(from: cities + [city])
        } catch {
            context.rollback()
            throw Self.map(error)
        }
    }

    @discardableResult
    func updateCustomName(
        id: UUID,
        customName: String?
    ) async throws -> CitySnapshotBatch {
        let context = ModelContext(modelContainer)
        do {
            let cities = try fetchCities(in: context)
            guard let city = cities.first(where: { $0.id == id }) else {
                throw CityError.notFound
            }

            let normalizedName = CityDisplay.normalizedCustomName(customName)
            guard city.customName != normalizedName else {
                return makeBatch(from: cities)
            }

            city.customName = normalizedName
            city.updatedAt = Date()
            try commit(context)
            CloudDataSyncInvalidation.post(.city, ids: [city.id])
            revision &+= 1
            return makeBatch(from: cities)
        } catch {
            context.rollback()
            throw Self.map(error)
        }
    }

    @discardableResult
    func deleteCity(id: UUID) async throws -> CitySnapshotBatch {
        try await deleteCities(ids: [id])
    }

    @discardableResult
    func deleteCities(ids: [UUID]) async throws -> CitySnapshotBatch {
        let context = ModelContext(modelContainer)
        do {
            let uniqueIDs = Set(ids)
            guard !uniqueIDs.isEmpty else {
                return makeBatch(from: try fetchCities(in: context))
            }

            let cities = try fetchCities(in: context)
            let byID = Dictionary(uniqueKeysWithValues: cities.map { ($0.id, $0) })
            guard uniqueIDs.allSatisfy({ byID[$0] != nil }) else {
                throw CityError.notFound
            }

            let remainingCities = cities.filter { !uniqueIDs.contains($0.id) }
            let groups = try context.fetch(
                FetchDescriptor<MeetingParticipantGroupModel>()
            )
            let now = Date()
            var changedGroupIDs: [UUID] = []
            for group in groups {
                let filteredMemberIDs = group.memberIDs.filter { memberID in
                    guard let cityID = UUID(uuidString: memberID) else {
                        return true
                    }
                    return !uniqueIDs.contains(cityID)
                }
                guard filteredMemberIDs != group.memberIDs else { continue }
                group.memberIDs = filteredMemberIDs
                group.updatedAt = now
                changedGroupIDs.append(group.id)
            }

            for id in uniqueIDs {
                guard let city = byID[id] else { throw CityError.notFound }
                context.delete(city)
            }
            try commit(context)
            CloudDataSyncInvalidation.post(
                .city,
                ids: Array(uniqueIDs)
            )
            CloudDataSyncInvalidation.post(
                .participantGroup,
                ids: changedGroupIDs
            )
            revision &+= 1
            return makeBatch(from: remainingCities)
        } catch {
            context.rollback()
            throw Self.map(error)
        }
    }

    @discardableResult
    func reorderCities(orderedIDs: [UUID]) async throws -> CitySnapshotBatch {
        let context = ModelContext(modelContainer)
        do {
            let cities = try fetchCities(in: context)
            let existingIDs = Set(cities.map(\.id))
            guard orderedIDs.count == existingIDs.count,
                  Set(orderedIDs) == existingIDs else {
                throw CityError.invalidOrder
            }
            guard cities.map(\.id) != orderedIDs else {
                return makeBatch(from: cities)
            }

            let byID = Dictionary(uniqueKeysWithValues: cities.map { ($0.id, $0) })
            var orderedCities: [CityModel] = []
            orderedCities.reserveCapacity(orderedIDs.count)
            let now = Date()
            for (index, id) in orderedIDs.enumerated() {
                guard let city = byID[id] else { throw CityError.notFound }
                city.sortIndex = index
                city.updatedAt = now
                orderedCities.append(city)
            }
            try commit(context)
            CloudDataSyncInvalidation.post(
                .city,
                ids: orderedIDs
            )
            revision &+= 1
            return makeBatch(from: orderedCities)
        } catch {
            context.rollback()
            throw Self.map(error)
        }
    }

    @discardableResult
    func updateWorkHoursAndWorkdays(
        id: UUID,
        workHours: WorkHours,
        workdays: Workweek
    ) async throws -> (batch: CitySnapshotBatch, workdaysChanged: Bool) {
        let context = ModelContext(modelContainer)
        do {
            guard Workweek.isValidStoredRawValue(workdays.rawValue) else {
                throw CityError.invalidWorkweek
            }
            let cities = try fetchCities(in: context)
            guard let city = cities.first(where: { $0.id == id }) else {
                throw CityError.notFound
            }

            let sanitizedHours = workHours.sanitized()
            let workdaysChanged = city.workdays != workdays
            guard workdaysChanged || city.workHours != sanitizedHours else {
                return (
                    makeBatch(from: cities),
                    false
                )
            }
            city.updateWorkHours(sanitizedHours)
            city.updateWorkdays(workdays)
            city.updatedAt = Date()
            try commit(context)
            CloudDataSyncInvalidation.post(.city, ids: [city.id])
            revision &+= 1
            return (
                makeBatch(from: cities),
                workdaysChanged
            )
        } catch {
            context.rollback()
            throw Self.map(error)
        }
    }

    private func fetchCities(in context: ModelContext) throws -> [CityModel] {
        let descriptor = FetchDescriptor<CityModel>(
            sortBy: [SortDescriptor(\.sortIndex)]
        )
        return try context.fetch(descriptor)
    }

    private func makeBatch(from cities: [CityModel]) -> CitySnapshotBatch {
        CitySnapshotBatch(
            cities: cities
                .sorted {
                    if $0.sortIndex == $1.sortIndex {
                        return $0.id.uuidString < $1.id.uuidString
                    }
                    return $0.sortIndex < $1.sortIndex
                }
                .map(CityRecordSnapshot.init(city:)),
            revision: revision
        )
    }

    private func commit(_ context: ModelContext) throws {
        try context.save()
    }

    /// 兼容旧版本字段的读取回退仍然保留；写回只在这里发生，且不占用主线程。
    private func migrateLegacyFieldsIfNeeded(
        in cities: [CityModel]
    ) -> [UUID] {
        var changedIDs: [UUID] = []
        for city in cities {
            var didChange = city.migrateLegacyWorkHoursIfNeeded()
            if city.migrateLegacyWorkdaysIfNeeded() {
                didChange = true
            }
            if didChange {
                city.updatedAt = Date()
                changedIDs.append(city.id)
            }
        }
        return changedIDs
    }

    private static func map(_ error: Error) -> CityError {
        if let cityError = error as? CityError {
            return cityError
        }
        return .databaseError(error.localizedDescription)
    }
}
