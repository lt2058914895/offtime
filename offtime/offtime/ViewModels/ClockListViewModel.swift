import Foundation
import Combine
import SwiftUI
import SwiftData
import os

@MainActor
final class ClockListViewModel: ObservableObject {
    @Published var cities: [CityModel] = []
    @Published var viewState: ViewState = .loading
    @Published var errorMessage: String?
    @Published var use24Hour: Bool = AppSettings.defaults.use24Hour
    @Published var currentDate: Date = Date()

    /// 管理模式下被勾选待删除的城市 ID
    @Published var selectedCityIds: Set<UUID> = []
    private(set) var hasLoadedCities = false
    
    private let cityService = CityService.shared
    private let timezoneService = TimezoneService.shared
    private let logger = Logger(subsystem: "lt.offtime", category: "ClockListViewModel")
    
    func loadCities() async {
        hasLoadedCities = true
        viewState = .loading
        do {
            let snapshots = try await CityService.loadSnapshots(
                modelContainer: cityService.modelContainer
            )
            cities = snapshots.map { $0.makeModel() }
            viewState = .idle
        } catch {
            viewState = .failure(String(localized: "db.read.failed"))
            errorMessage = String(localized: "db.read.failed.restart")
        }
    }

    func loadCitiesIfNeeded() async {
        guard !hasLoadedCities else { return }
        await loadCities()
    }
    
    /// 静默重新加载城市列表
    func reloadCitiesSilently() async {
        do {
            let snapshots = try await CityService.loadSnapshots(
                modelContainer: cityService.modelContainer
            )
            cities = snapshots.map { $0.makeModel() }
        } catch {
            errorMessage = String(localized: "db.read.failed")
        }
    }
    
    func addCity(cityName: String, cityEn: String, timezoneId: String, country: String = "") {
        do {
            try cityService.addCity(cityName: cityName, cityEn: cityEn, timezoneId: timezoneId, country: country)
            Task { await loadCities() }
            Haptics.success()
        } catch CityError.alreadyExists {
            errorMessage = String(localized: "clock.city.exists")
            Haptics.warning()
        } catch {
            errorMessage = String(localized: "clock.add.failed")
            Haptics.error()
        }
    }

    // MARK: - 国家码解析

    /// 城市国家码：优先取模型字段，旧数据为空时从内置城市目录按 英文名+时区 补全
    func countryCode(for city: CityModel) -> String {
        if !city.country.isEmpty { return city.country }
        return CityService.countryCode(cityEn: city.cityEn, timezoneId: city.timezoneId)
    }
    
    func deleteCity(id: UUID) {
        do {
            try cityService.deleteCity(id: id)
            Task { await loadCities() }
            Haptics.medium()
        } catch {
            errorMessage = String(localized: "clock.delete.failed")
            Haptics.error()
        }
    }
    
    // MARK: - 管理模式批量选择
    
    /// 时钟列表只展示目标城市。当前城市已有记录保留在数据库中，但暂时隐藏。
    func visibleCities(
        currentCityName: String?,
        currentCityEn: String?,
        currentTimezoneId: String
    ) -> [CityModel] {
        let matched = CityService.matchCity(
            cityName: currentCityName ?? "",
            timezoneId: currentTimezoneId
        )
        let resolvedName = currentCityName ?? matched.name
        let resolvedEn = currentCityEn ?? matched.en
        return cities.filter { city in
            !CityIdentity.isSameCity(
                cityName: city.cityName,
                cityEn: city.cityEn,
                timezoneId: city.timezoneId,
                otherCityName: resolvedName,
                otherCityEn: resolvedEn,
                otherTimezoneId: currentTimezoneId
            )
        }
    }
    
    func toggleSelection(id: UUID) {
        if selectedCityIds.contains(id) {
            selectedCityIds.remove(id)
        } else {
            selectedCityIds.insert(id)
        }
        Haptics.selection()
    }
    
    func selectCities(ids: [UUID]) {
        selectedCityIds = Set(ids)
    }
    
    func clearSelection() {
        selectedCityIds.removeAll()
    }
    
    func deleteSelectedCities() {
        let ids = Array(selectedCityIds)
        guard !ids.isEmpty else { return }
        do {
            try cityService.deleteCities(ids: ids)
            selectedCityIds.removeAll()
            Task { await loadCities() }
            Haptics.medium()
        } catch {
            errorMessage = String(localized: "clock.delete.failed")
            Task { await loadCities() }
            Haptics.error()
        }
    }
    
    func reorderCities(_ cities: [CityModel]) {
        let visibleIDs = Set(cities.map(\.id))
        let hiddenCities = self.cities.filter { !visibleIDs.contains($0.id) }
        let persistedOrder = cities + hiddenCities
        do {
            try cityService.reorderCityIDs(persistedOrder.map(\.id))
            self.cities = persistedOrder
            Haptics.light()
        } catch {
            errorMessage = String(localized: "clock.reorder.failed")
        }
    }
    
    // MARK: - 时间格式化（委托 TimezoneService）
    
    func getLocalTime(city: CityModel) -> String {
        if use24Hour {
            return timezoneService.getLocalTime24(timezoneId: city.timezoneId, date: currentDate) ?? String(localized: "clock.time.parse.failed")
        } else {
            return timezoneService.getLocalTime12(timezoneId: city.timezoneId, date: currentDate) ?? String(localized: "clock.time.parse.failed")
        }
    }
    
    func getLocalDate(city: CityModel) -> String {
        return timezoneService.getLocalDate(timezoneId: city.timezoneId, date: currentDate) ?? String(localized: "clock.date.parse.failed")
    }
    
    func getLocalWeekday(city: CityModel) -> String {
        return timezoneService.getLocalWeekday(timezoneId: city.timezoneId, date: currentDate) ?? ""
    }
    
    func getTimeDifference(city: CityModel, localTimezoneId: String) -> (offset: String, crossDay: String?) {
        return timezoneService.getTimeDifferenceBetween(sourceTimezoneId: localTimezoneId, targetTimezoneId: city.timezoneId, date: currentDate)
    }
    
    func isDaytime(city: CityModel) -> Bool {
        return timezoneService.isDaytime(timezoneId: city.timezoneId, date: currentDate)
    }
    
    func getDSTStatus(city: CityModel) -> String? {
        return timezoneService.getDSTStatus(timezoneId: city.timezoneId, date: currentDate)
    }

    func getWorkingHoursOverlap(
        city: CityModel,
        localTimezoneId: String,
        localCityName: String? = nil,
        localCityEn: String? = nil,
        localWorkHours: WorkHours = AppSettings.storedLocalWorkHours,
        localWorkdays: Workweek = .default
    ) -> WorkingHoursOverlap {
        let isCurrentCity = CityIdentity.isSameCity(
            cityName: city.cityName,
            cityEn: city.cityEn,
            timezoneId: city.timezoneId,
            otherCityName: localCityName,
            otherCityEn: localCityEn,
            otherTimezoneId: localTimezoneId
        )
        // 当前城市卡片的两侧都必须使用全局作息，避免城市模型中的旧配置覆盖全局设置。
        let targetWorkHours = isCurrentCity ? localWorkHours : city.workHours
        let targetWorkdays = isCurrentCity ? localWorkdays : city.workdays
        return timezoneService.getWorkingHoursOverlap(
            timezoneId: city.timezoneId,
            date: currentDate,
            localTimezoneId: localTimezoneId,
            localWorkStartMinutes: localWorkHours.startMinutes,
            localWorkEndMinutes: localWorkHours.endMinutes,
            targetWorkStartMinutes: targetWorkHours.startMinutes,
            targetWorkEndMinutes: targetWorkHours.endMinutes,
            localWorkdays: localWorkdays,
            targetWorkdays: targetWorkdays
        )
    }
    
    func copyTimeText(city: CityModel) -> String {
        let time = getLocalTime(city: city)
        let date = getLocalDate(city: city)
        let weekday = getLocalWeekday(city: city)
        let name = CityDisplay.primaryName(cityName: city.cityName, cityEn: city.cityEn)
        return [name, date, weekday, time]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
    
    func dismissError() {
        errorMessage = nil
    }
}
