import Foundation
import SwiftData
import Combine

/// App 启动后并行预加载城市快照和城市目录；页面只消费内存缓存。
@MainActor
final class CityDataPreloader: ObservableObject {
    static let shared = CityDataPreloader()

    @Published private(set) var citySnapshots: [CityRecordSnapshot] = []
    @Published private(set) var cityCatalog: [CitySuggestion]?
    @Published private(set) var revision = 0
    @Published private(set) var isCityDataLoaded = false

    private var didStart = false
    private var reloadTask: Task<Void, Never>?
    private var cityStoreObserver: NSObjectProtocol?

    private init() {
        cityStoreObserver = NotificationCenter.default.addObserver(
            forName: .cityStoreDidChange,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor [weak self] in
                self?.reloadCitySnapshots()
            }
        }
    }

    func start() {
        guard !didStart else { return }
        didStart = true

        Task(priority: .utility) {
            // 让首屏先完成一次布局，再启动非关键数据预取。
            await Task.yield()
            async let snapshots = CityService.loadSnapshots(
                modelContainer: CityService.shared.modelContainer,
                priority: .utility
            )
            async let catalog = Task.detached(priority: .utility) {
                CityService.allCities()
            }.value

            do {
                applyCitySnapshots(try await snapshots)
            } catch {
                applyCitySnapshots([])
            }
            cityCatalog = await catalog
        }
    }

    func reloadCitySnapshots() {
        reloadTask?.cancel()
        reloadTask = Task {
            guard let snapshots = try? await CityService.loadSnapshots(
                modelContainer: CityService.shared.modelContainer
            ), !Task.isCancelled else {
                return
            }
            applyCitySnapshots(snapshots)
        }
    }

    private func applyCitySnapshots(_ snapshots: [CityRecordSnapshot]) {
        citySnapshots = snapshots
        isCityDataLoaded = true
        revision += 1
    }

    deinit {
        reloadTask?.cancel()
        if let cityStoreObserver {
            NotificationCenter.default.removeObserver(cityStoreObserver)
        }
    }
}
