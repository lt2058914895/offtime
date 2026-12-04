import Foundation
import SwiftData
import WidgetKit
import os

@MainActor
enum WidgetSnapshotService {
    nonisolated private static let logger = Logger(subsystem: "lt.offtime", category: "WidgetSnapshotService")

    static func publish(modelContainer: ModelContainer, settings: AppSettings) {
        let localTimezoneId = settings.currentCityTimezoneId ?? TimeZone.current.identifier
        let use24Hour = settings.use24Hour
        let themeMode = WidgetThemeMode(rawValue: settings.themeMode.rawValue)
        let widgetTheme = settings.widgetCustomTheme
        let localWorkHours = settings.localWorkHours

        Task.detached(priority: .utility) {
            publishSnapshot(
                modelContainer: modelContainer,
                localTimezoneId: localTimezoneId,
                localWorkHours: localWorkHours,
                use24Hour: use24Hour,
                themeMode: themeMode,
                widgetTheme: widgetTheme
            )
        }
    }

    nonisolated private static func publishSnapshot(
        modelContainer: ModelContainer,
        localTimezoneId: String,
        localWorkHours: WorkHours,
        use24Hour: Bool,
        themeMode: WidgetThemeMode?,
        widgetTheme: ThemeStyleConfiguration
    ) {
        do {
            let descriptor = FetchDescriptor<CityModel>(sortBy: [SortDescriptor(\.sortIndex)])
            let context = ModelContext(modelContainer)
            let cities = try context.fetch(descriptor)

            let snapshots = cities.map { city in
                let isLocal = city.timezoneId == localTimezoneId
                let workHours = isLocal ? localWorkHours : city.workHours
                return WidgetCitySnapshot(
                    id: city.id.uuidString,
                    cityName: city.cityName,
                    cityEn: city.cityEn,
                    countryCode: city.country,
                    timezoneId: city.timezoneId,
                    workStartMinutes: workHours.startMinutes,
                    workEndMinutes: workHours.endMinutes,
                    isLocal: isLocal
                )
            }

            let snapshot = WidgetSnapshot(
                cities: snapshots,
                localTimezoneId: localTimezoneId,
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
        } catch {
            logger.error("发布 Widget 快照失败: \(error.localizedDescription)")
        }
    }

}
