import Foundation
import Combine
import SwiftUI
import SwiftData
import os

@MainActor
final class ClockListViewModel: ObservableObject {
    @Published var errorMessage: String?
    @Published var use24Hour: Bool = AppSettings.defaults.use24Hour
    @Published var currentDate: Date = Date()

    /// 管理模式下被勾选待删除的城市 ID
    @Published var selectedCityIds: Set<UUID> = []
    
    private let timezoneService = TimezoneService.shared

    // MARK: - 国家码解析

    /// 城市国家码：优先取模型字段，旧数据为空时从内置城市目录按 英文名+时区 补全
    func countryCode(for city: CityRecordSnapshot) -> String {
        if !city.country.isEmpty { return city.country }
        return CityService.countryCode(cityEn: city.cityEn, timezoneId: city.timezoneId)
    }
    
    // MARK: - 管理模式批量选择
    
    /// 时钟列表只展示目标城市。当前城市已有记录保留在数据库中，但暂时隐藏。
    func visibleCities(
        from cities: [CityRecordSnapshot],
        currentLocation: CurrentLocation
    ) -> [CityRecordSnapshot] {
        guard case .city(let currentName, let currentEn, let currentTimezoneId) = currentLocation else {
            return cities
        }
        return cities.filter { city in
            !CityIdentity.isSameCity(
                cityName: city.cityName,
                cityEn: city.cityEn,
                timezoneId: city.timezoneId,
                otherCityName: currentName,
                otherCityEn: currentEn,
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
    
    // MARK: - 时间格式化（委托 TimezoneService）
    
    func getLocalTime(city: CityRecordSnapshot) -> String {
        if use24Hour {
            return timezoneService.getLocalTime24(timezoneId: city.timezoneId, date: currentDate) ?? String(localized: "clock.time.parse.failed")
        } else {
            return timezoneService.getLocalTime12(timezoneId: city.timezoneId, date: currentDate) ?? String(localized: "clock.time.parse.failed")
        }
    }
    
    func getLocalDate(city: CityRecordSnapshot) -> String {
        return timezoneService.getLocalDate(timezoneId: city.timezoneId, date: currentDate) ?? String(localized: "clock.date.parse.failed")
    }
    
    func getLocalWeekday(city: CityRecordSnapshot) -> String {
        return timezoneService.getLocalWeekday(timezoneId: city.timezoneId, date: currentDate) ?? ""
    }
    
    func getTimeDifference(city: CityRecordSnapshot, localTimezoneId: String) -> (offset: String, crossDay: String?) {
        return timezoneService.getTimeDifferenceBetween(sourceTimezoneId: localTimezoneId, targetTimezoneId: city.timezoneId, date: currentDate)
    }
    
    func isDaytime(city: CityRecordSnapshot) -> Bool {
        return timezoneService.isDaytime(timezoneId: city.timezoneId, date: currentDate)
    }
    
    func getDSTStatus(city: CityRecordSnapshot) -> String? {
        return timezoneService.getDSTStatus(timezoneId: city.timezoneId, date: currentDate)
    }

    func getWorkingHoursOverlap(
        city: CityRecordSnapshot,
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
    
    func copyTimeText(city: CityRecordSnapshot) -> String {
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
