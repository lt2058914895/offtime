import Foundation
import Combine
import SwiftUI
import SwiftData
import os

@MainActor
final class ClockListViewModel: ObservableObject {
    @Published var errorMessage: String?
    @Published var toastMessage: String?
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
    
    /// 世界时钟展示全部城市记录；同一条真实城市可以按不同称呼、作息独立存在。
    func visibleCities(
        from cities: [CityRecordSnapshot]
    ) -> [CityRecordSnapshot] {
        cities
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
        localWorkHours: WorkHours = AppSettings.storedLocalWorkHours,
        localWorkdays: Workweek = .default
    ) -> WorkingHoursOverlap {
        let targetWorkHours = city.workHours
        let targetWorkdays = city.workdays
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
        let name = CityDisplay.primaryName(
            cityName: city.cityName,
            cityEn: city.cityEn,
            customName: city.customName
        )
        return [name, date, weekday, time]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
    
    func dismissError() {
        errorMessage = nil
    }
}
