import Foundation
import WidgetKit
import os

nonisolated enum WidgetSnapshotService {
    nonisolated private static let logger = Logger(subsystem: "lt.offtime", category: "WidgetSnapshotService")

    @MainActor
    static func publish(snapshots: [CityRecordSnapshot], settings: AppSettings) {
        let localTimezoneId = settings.currentLocation.timezoneId
        let usesSystemTimezone = settings.currentLocation.cityNames == nil
        let use24Hour = settings.use24Hour
        let themeMode = WidgetThemeMode(rawValue: settings.themeMode.rawValue)
        let widgetTheme = settings.widgetCustomTheme
        let currentCityName = settings.currentLocation.cityNames?.name
        let currentCityEn = settings.currentLocation.cityNames?.en

        Task {
            await WidgetSnapshotPublisher.shared.publish(
                snapshots: snapshots,
                localTimezoneId: localTimezoneId,
                usesSystemTimezone: usesSystemTimezone,
                currentCityName: currentCityName,
                currentCityEn: currentCityEn,
                use24Hour: use24Hour,
                themeMode: themeMode,
                widgetTheme: widgetTheme
            )
        }
    }

    nonisolated fileprivate static func publishSnapshot(
        snapshots: [CityRecordSnapshot],
        localTimezoneId: String,
        usesSystemTimezone: Bool,
        currentCityName: String?,
        currentCityEn: String?,
        use24Hour: Bool,
        themeMode: WidgetThemeMode?,
        widgetTheme: ThemeStyleConfiguration
    ) {
        let widgetCities = snapshots.compactMap { city -> WidgetCitySnapshot? in
            if let currentCityName, let currentCityEn,
               CityIdentity.isSameCity(
                    cityName: city.cityName,
                    cityEn: city.cityEn,
                    timezoneId: city.timezoneId,
                    otherCityName: currentCityName,
                    otherCityEn: currentCityEn,
                    otherTimezoneId: localTimezoneId
               ) {
                return nil
            }
            return WidgetCitySnapshot(
                id: city.id.uuidString,
                cityName: city.cityName,
                cityEn: city.cityEn,
                countryCode: city.country,
                timezoneId: city.timezoneId,
                workStartMinutes: city.workHours.startMinutes,
                workEndMinutes: city.workHours.endMinutes,
                isLocal: false
            )
        }

        let snapshot = WidgetSnapshot(
            cities: widgetCities,
            localTimezoneId: localTimezoneId,
            usesSystemTimezone: usesSystemTimezone,
            use24Hour: use24Hour,
            themeMode: themeMode,
            widgetTheme: widgetTheme,
            updatedAt: Date()
        )

        // 内容没变化就不写盘、也不请求刷新：WidgetKit 的刷新次数有配额，
        // 被浪费掉会让真正需要刷新的时候（加了城市）反而刷不出来。
        if WidgetSnapshotStore.isUpToDate(with: snapshot) {
            logger.debug("Widget 快照内容未变化，跳过刷新")
            return
        }

        guard WidgetSnapshotStore.save(snapshot) else { return }
        WidgetCenter.shared.reloadAllTimelines()
    }

}

private actor WidgetSnapshotPublisher {
    static let shared = WidgetSnapshotPublisher()

    func publish(
        snapshots: [CityRecordSnapshot],
        localTimezoneId: String,
        usesSystemTimezone: Bool,
        currentCityName: String?,
        currentCityEn: String?,
        use24Hour: Bool,
        themeMode: WidgetThemeMode?,
        widgetTheme: ThemeStyleConfiguration
    ) {
        WidgetSnapshotService.publishSnapshot(
            snapshots: snapshots,
            localTimezoneId: localTimezoneId,
            usesSystemTimezone: usesSystemTimezone,
            currentCityName: currentCityName,
            currentCityEn: currentCityEn,
            use24Hour: use24Hour,
            themeMode: themeMode,
            widgetTheme: widgetTheme
        )
    }
}
