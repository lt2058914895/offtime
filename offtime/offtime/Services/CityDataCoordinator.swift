import Combine
import Foundation

/// 时钟数据的唯一入口。查询会合并为一个任务，只有仓储提交后的快照才会发布给 UI。
@MainActor
final class CityDataCoordinator: ObservableObject {
    @Published private(set) var cities: [CityRecordSnapshot] = []
    @Published private(set) var viewState: ViewState = .loading
    @Published private(set) var revision: UInt64 = 0
    @Published private(set) var errorMessage: String?

    /// 城市数据提交成功后的统一发布点，用于 Widget、设置版本等派生状态。
    var onCommitted: (@MainActor ([CityRecordSnapshot]) async -> Void)?

    private var repository: CityRepository?
    private var loadTask: Task<Void, Never>?
    private var hasLoaded = false

    var isConfigured: Bool { repository != nil }

    func configure(repository: CityRepository?) {
        self.repository = repository
    }

    /// 生成不持有协调器的快照提供者，供 AppEnvironment 按需读取已提交城市。
    func makeSnapshotProvider() -> () -> [CityRecordSnapshot] {
        { [weak self] in
            self?.cities ?? []
        }
    }

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await refresh()
    }

    func refresh() async {
        if let loadTask {
            await loadTask.value
            return
        }
        guard let repository else {
            viewState = .failure(String(localized: "db.read.failed"))
            errorMessage = String(localized: "db.read.failed.restart")
            return
        }

        viewState = .loading
        let task = Task { [weak self] in
            do {
                let batch = try await repository.loadSnapshot()
                self?.apply(batch)
            } catch {
                self?.viewState = .failure(String(localized: "db.read.failed"))
                self?.errorMessage = String(localized: "db.read.failed.restart")
            }
        }
        loadTask = task
        await task.value
        loadTask = nil
        hasLoaded = viewState == .idle
    }

    func addCity(
        cityName: String,
        cityEn: String,
        timezoneId: String,
        country: String,
        customName: String? = nil
    ) async throws {
        let repository = try requireRepository()
        let batch = try await repository.addCity(
            cityName: cityName,
            cityEn: cityEn,
            timezoneId: timezoneId,
            country: country,
            customName: customName
        )
        await applyCommitted(batch)
    }

    func updateCustomName(
        id: UUID,
        customName: String?
    ) async throws {
        let repository = try requireRepository()
        let batch = try await repository.updateCustomName(
            id: id,
            customName: customName
        )
        await applyCommitted(batch)
    }

    func deleteCity(id: UUID) async throws {
        let repository = try requireRepository()
        let batch = try await repository.deleteCity(id: id)
        await applyCommitted(batch)
    }

    func deleteCities(ids: [UUID]) async throws {
        let repository = try requireRepository()
        let batch = try await repository.deleteCities(ids: ids)
        await applyCommitted(batch)
    }

    func reorderCities(orderedIDs: [UUID]) async throws {
        let repository = try requireRepository()
        let batch = try await repository.reorderCities(orderedIDs: orderedIDs)
        await applyCommitted(batch)
    }

    @discardableResult
    func updateWorkHoursAndWorkdays(
        id: UUID,
        workHours: WorkHours,
        workdays: Workweek
    ) async throws -> Bool {
        let repository = try requireRepository()
        let result = try await repository.updateWorkHoursAndWorkdays(
            id: id,
            workHours: workHours,
            workdays: workdays
        )
        await applyCommitted(result.batch)
        return result.workdaysChanged
    }

    func dismissError() {
        errorMessage = nil
    }

    private func applyCommitted(_ batch: CitySnapshotBatch) async {
        let previousRevision = revision
        apply(batch)
        hasLoaded = true
        if batch.revision > previousRevision {
            await onCommitted?(batch.cities)
        }
    }

    private func apply(_ batch: CitySnapshotBatch) {
        guard batch.revision >= revision else { return }
        revision = batch.revision
        cities = batch.cities
        viewState = .idle
        errorMessage = nil
    }

    private func requireRepository() throws -> CityRepository {
        guard let repository else {
            throw CityError.storeUnavailable
        }
        return repository
    }
}
