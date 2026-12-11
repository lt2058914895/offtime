import SwiftUI
import SwiftData
import Combine
import os

@MainActor
final class AppEnvironment: ObservableObject {
    @Published var settings: AppSettings = AppSettings.defaults
    
    /// SwiftData ModelContainer，App 启动时创建一次，全生命周期复用。
    /// 持久化与内存兜底均失败时为 nil，由根视图展示不可用提示。
    let modelContainer: ModelContainer?
    /// 城市数据唯一仓储；主线程只持有引用，不直接访问 CityModel。
    let cityRepository: CityRepository?
    /// 持久化数据库无法打开时禁止继续使用临时内存库，避免新增数据静默丢失。
    let isUsingEphemeralStore: Bool
    
    /// 是否已完成首启引导（新用户为 false，已完成引导的用户为 true）
    @Published var onboardingCompleted: Bool = false
    /// 城市数据版本号：导入/批量删除等改变城市列表的操作后递增，监听方据此刷新本地缓存
    @Published var citiesRevision: Int = 0
    /// 全局分钟时钟：列表与详情页共享，避免每个 ViewModel 重复注册 RunLoop Timer
    @Published private(set) var currentDate = Date()
    /// 自动同步提醒失败时的全局提示
    @Published var reminderSyncMessage: String?
    /// 原数据库无法恢复、已创建空库时的一次性提示。
    @Published var storageRecoveryMessage: String?

    private let logger = Logger(subsystem: "lt.offtime", category: "AppEnvironment")
    private var minuteTimer: Timer?
    private let backupService = PersistentStoreBackupService()
    private let localWorkdayRescheduleCoordinator = ReminderRescheduleCoordinator()
    /// 城市快照的内存提供者。Widget 必须复用已提交快照，不能再次查询数据库。
    var citySnapshotProvider: (() -> [CityRecordSnapshot])?

    init() {
        let schema = Schema(versionedSchema: AppStoreSchemaV2.self)
        let storeURL = backupService.storeURL
        do {
            _ = try backupService.createBackupIfNeeded(for: storeURL)
        } catch {
            logger.error("SwiftData 存储备份失败: \(error.localizedDescription)")
        }

        let resolvedContainer: ModelContainer?
        var usesEphemeralStore = false
        var recoveredStoreAfterFailure = false
        do {
            let config = ModelConfiguration(schema: schema, url: storeURL)
            resolvedContainer = try ModelContainer(
                for: schema,
                migrationPlan: AppStoreMigrationPlan.self,
                configurations: [config]
            )
        } catch {
            logger.error("SwiftData 迁移失败，准备恢复备份: \(error.localizedDescription)")

            do {
                guard let backup = backupService.latestBackup(for: storeURL) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                try backupService.restore(backup, to: storeURL)
                let config = ModelConfiguration(schema: schema, url: storeURL)
                resolvedContainer = try ModelContainer(
                    for: schema,
                    migrationPlan: AppStoreMigrationPlan.self,
                    configurations: [config]
                )
            } catch {
                logger.error("SwiftData 恢复备份后仍失败，隔离坏库: \(error.localizedDescription)")
                _ = try? backupService.quarantineCurrentStore(at: storeURL)

                do {
                    let config = ModelConfiguration(schema: schema, url: storeURL)
                    resolvedContainer = try ModelContainer(
                        for: schema,
                        migrationPlan: AppStoreMigrationPlan.self,
                        configurations: [config]
                    )
                    recoveredStoreAfterFailure = true
                } catch {
                    logger.error("SwiftData 新存储创建失败，回退内存模式: \(error.localizedDescription)")
                    if let fallbackContainer = try? ModelContainer(
                        for: schema,
                        configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
                    ) {
                        resolvedContainer = fallbackContainer
                        usesEphemeralStore = true
                    } else {
                        logger.error("SwiftData 内存兜底也失败，应用进入存储不可用状态")
                        resolvedContainer = nil
                    }
                }
            }
        }
        modelContainer = resolvedContainer
        if let resolvedContainer, !usesEphemeralStore {
            cityRepository = CityRepository(modelContainer: resolvedContainer)
        } else {
            cityRepository = nil
        }
        isUsingEphemeralStore = usesEphemeralStore
        storageRecoveryMessage = recoveredStoreAfterFailure
            ? String(localized: "storage.recovered.message")
            : nil
        // 立即注入 CityService，确保任何后续调用都能访问 ModelContext
        if let resolvedContainer, !usesEphemeralStore {
            CityService.shared.configure(modelContainer: resolvedContainer)
        }
        // 首帧渲染前同步读取引导状态，避免非新用户进入 App 时引导页一闪而过
        loadOnboardingState()
    }

    /// App 启动后调用：加载引导状态与设置
    func setup() {
        loadOnboardingState()
        guard !isUsingEphemeralStore, modelContainer != nil else { return }
        loadSettings()
    }

    // MARK: - 分钟时钟

    func startMinuteClock() {
        currentDate = Date()
        guard minuteTimer == nil else { return }

        let nextMinute = Calendar.current.nextDate(
            after: Date(),
            matching: DateComponents(second: 0, nanosecond: 0),
            matchingPolicy: .nextTime
        ) ?? Date().addingTimeInterval(60)
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                self?.currentDate = Date()
            }
        }
        timer.tolerance = 5
        timer.fireDate = nextMinute
        RunLoop.main.add(timer, forMode: .common)
        minuteTimer = timer
    }

    func stopMinuteClock() {
        minuteTimer?.invalidate()
        minuteTimer = nil
    }

    // MARK: - Widget 数据同步

    func publishWidgetSnapshot() {
        guard !isUsingEphemeralStore else { return }
        guard let citySnapshotProvider else { return }
        WidgetSnapshotService.publish(
            snapshots: citySnapshotProvider(),
            settings: settings
        )
    }

    func publishWidgetSnapshot(snapshots: [CityRecordSnapshot]) {
        guard !isUsingEphemeralStore else { return }
        WidgetSnapshotService.publish(snapshots: snapshots, settings: settings)
    }

    // MARK: - 引导状态

    /// 启动、回到前台或 Pro 权益变化时调用。同步会同时补齐通知权限恢复后的提醒，
    /// 并在 Pro 音效失效时自动回退到免费音效。
    @discardableResult
    func synchronizeReminders(isProUnlocked: Bool) async -> ReminderSchedulingReport {
        // 即使通知权限关闭，也先把已失效的 Pro 音效落回免费音效，
        // 保证设置页与后续重新开启通知时的状态一致。
        ReminderSoundPreferences.resolvedDefault(isProUnlocked: isProUnlocked)
        guard !isUsingEphemeralStore, let modelContainer else {
            return ReminderSchedulingReport()
        }
        let reminderService = CityReminderService(
            modelContainer: modelContainer,
            isProUnlocked: { isProUnlocked }
        )
        let report = await reminderService.synchronize()
        await MeetingReminderService.shared.rescheduleAll(in: modelContainer)
        if report.hasFailures {
            reminderSyncMessage = String(
                format: String(localized: "reminder.sync.failed"),
                report.failures.count
            )
        }
        return report
    }

    /// 用户可能从系统日历删除由 App 创建的事件；回到前台时清理对应的本地日程记录。
    @discardableResult
    func synchronizeCalendarSchedules() async -> Int {
        guard !isUsingEphemeralStore, let modelContainer else { return 0 }
        let context = modelContainer.mainContext
        guard let meetings = try? context.fetch(FetchDescriptor<MeetingModel>()) else {
            return 0
        }

        var removedCount = 0
        for meeting in meetings where meeting.scheduleSource == .systemCalendar {
            let status = await MeetingCalendarService.shared.eventStatus(
                for: meeting.calendarEvent
            )
            guard status == .missing else { continue }
            context.delete(meeting)
            removedCount += 1
        }

        if removedCount > 0 {
            try? context.save()
        }
        return removedCount
    }

    private func loadOnboardingState() {
        onboardingCompleted = UserDefaults.standard.bool(forKey: "onboarding_completed")
    }

    func completeOnboarding() {
        UserDefaults.standard.set(true, forKey: "onboarding_completed")
        onboardingCompleted = true
    }

    // MARK: - 设置

    func loadSettings() {
        let use24Hour = UserDefaults.standard.object(forKey: "settings_use24Hour") as? Bool
            ?? Locale.systemUses24Hour
        let themeMode = ThemeMode(
            rawValue: UserDefaults.standard.integer(forKey: "settings_themeMode")
        ) ?? .system
        let widgetCustomTheme = ThemeStyleConfiguration(
            accentColor: Self.loadAccentColor(forKey: "settings_custom_widget_accent"),
            customAccentColor: Self.loadColor(forKey: "settings_custom_widget_custom_accent"),
            backgroundColor: Self.loadColor(forKey: "settings_custom_widget_background"),
            backgroundPhoto: Self.loadBackgroundPhoto(
                forKey: "settings_custom_widget_background_photo"
            )
        )
        let storedCurrentCityTimezoneId = UserDefaults.standard.string(
            forKey: "settings_currentCityTimezoneId"
        )
        let storedCurrentCityName = UserDefaults.standard.string(forKey: "settings_currentCityName")
        let storedCurrentCityEn = UserDefaults.standard.string(forKey: "settings_currentCityEn")
        let currentCityName = storedCurrentCityName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentCityTimezoneId: String
        let currentCityEn: String?
        if let currentCityName, !currentCityName.isEmpty {
            currentCityTimezoneId = storedCurrentCityTimezoneId ?? TimeZone.current.identifier
            let matched = CityService.matchCity(
                cityName: currentCityName,
                timezoneId: currentCityTimezoneId
            )
            currentCityEn = storedCurrentCityEn ?? matched.en
        } else {
            // 设备时区模式必须跟随系统变化，而不是冻结在首次选择时。
            currentCityTimezoneId = TimeZone.current.identifier
            currentCityEn = nil
        }
        let localWorkdayMask = UserDefaults.standard.object(
            forKey: AppSettings.localWorkdayDefaultsKey
        ) as? Int
        let localWorkHours = loadLocalWorkHours()
        settings = AppSettings(
            use24Hour: use24Hour,
            themeMode: themeMode,
            widgetCustomTheme: widgetCustomTheme,
            currentCityTimezoneId: currentCityTimezoneId,
            currentCityName: currentCityName?.isEmpty == false ? currentCityName : nil,
            currentCityEn: currentCityEn,
            localWorkStartMinutes: localWorkHours.startMinutes,
            localWorkEndMinutes: localWorkHours.endMinutes,
            localWorkdayMask: Workweek(storedRawValue: localWorkdayMask).rawValue
        )

    }

    func updateSettings(_ newSettings: AppSettings) {
        guard Workweek.isValidStoredRawValue(newSettings.localWorkdayMask) else {
            return
        }
        let localWorkdaysChanged = settings.localWorkdays != newSettings.localWorkdays
        UserDefaults.standard.set(newSettings.use24Hour, forKey: "settings_use24Hour")
        UserDefaults.standard.set(newSettings.themeMode.rawValue, forKey: "settings_themeMode")
        Self.saveAccentColor(newSettings.widgetCustomTheme.accentColor, forKey: "settings_custom_widget_accent")
        Self.saveColor(newSettings.widgetCustomTheme.customAccentColor, forKey: "settings_custom_widget_custom_accent")
        Self.saveColor(newSettings.widgetCustomTheme.backgroundColor, forKey: "settings_custom_widget_background")
        Self.saveBackgroundPhoto(
            newSettings.widgetCustomTheme.backgroundPhoto,
            forKey: "settings_custom_widget_background_photo"
        )
        if let timezoneId = newSettings.currentCityTimezoneId {
            UserDefaults.standard.set(timezoneId, forKey: "settings_currentCityTimezoneId")
        } else {
            UserDefaults.standard.removeObject(forKey: "settings_currentCityTimezoneId")
        }
        if let name = newSettings.currentCityName {
            UserDefaults.standard.set(name, forKey: "settings_currentCityName")
        } else {
            UserDefaults.standard.removeObject(forKey: "settings_currentCityName")
        }
        if let en = newSettings.currentCityEn {
            UserDefaults.standard.set(en, forKey: "settings_currentCityEn")
        } else {
            UserDefaults.standard.removeObject(forKey: "settings_currentCityEn")
        }
        UserDefaults.standard.set(
            newSettings.localWorkdays.rawValue,
            forKey: AppSettings.localWorkdayDefaultsKey
        )
        UserDefaults.standard.set(
            newSettings.localWorkHours.startMinutes,
            forKey: AppSettings.localWorkStartDefaultsKey
        )
        UserDefaults.standard.set(
            newSettings.localWorkHours.endMinutes,
            forKey: AppSettings.localWorkEndDefaultsKey
        )
        settings = newSettings
        if onboardingCompleted {
            publishWidgetSnapshot()
        }
        if onboardingCompleted && localWorkdaysChanged {
            rescheduleRemindersForLocalWorkdayChange()
        }
    }

    /// 首帧只读取已保存作息；旧数据迁移由后台启动任务完成。
    private func loadLocalWorkHours() -> WorkHours {
        let defaults = UserDefaults.standard
        if let startMinutes = defaults.object(forKey: AppSettings.localWorkStartDefaultsKey) as? Int,
           let endMinutes = defaults.object(forKey: AppSettings.localWorkEndDefaultsKey) as? Int {
            let stored = WorkHours(startMinutes: startMinutes, endMinutes: endMinutes).sanitized()
            persistLocalWorkHours(stored, to: defaults)
            return stored
        }

        guard !defaults.bool(forKey: AppSettings.localWorkHoursMigrationDefaultsKey) else {
            let stored = AppSettings.storedLocalWorkHours
            persistLocalWorkHours(stored, to: defaults)
            return stored
        }

        return AppSettings.storedLocalWorkHours
    }

    /// 在后台读取城市快照后迁移旧版按城市保存的作息；首屏不执行该查询。
    func migrateLegacySettingsIfNeeded(snapshots: [CityRecordSnapshot]) async {
        guard onboardingCompleted else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: AppSettings.localWorkHoursMigrationDefaultsKey),
              !isUsingEphemeralStore else {
            return
        }

        let timezoneId = defaults.string(forKey: "settings_currentCityTimezoneId")
            ?? TimeZone.current.identifier
        let cityName = defaults.string(forKey: "settings_currentCityName")
        let currentCity = snapshots.first { city in
            guard city.timezoneId == timezoneId else { return false }
            guard let cityName, !cityName.isEmpty else { return true }
            return city.cityName == cityName
                || CityIdentity.key(cityEn: city.cityEn, timezoneId: city.timezoneId)
                    == CityIdentity.key(cityEn: cityName, timezoneId: city.timezoneId)
        }
        let sourceCity = currentCity
            ?? snapshots.first { $0.timezoneId == timezoneId }
            ?? snapshots.first
        let hours = (sourceCity.map {
            WorkHours(
                startMinutes: $0.localWorkStartMinutes,
                endMinutes: $0.localWorkEndMinutes
            )
        } ?? WorkHours(
            startMinutes: MinuteTime.defaultWorkStartMinutes,
            endMinutes: MinuteTime.defaultWorkEndMinutes
        )).sanitized()
        persistLocalWorkHours(hours, to: defaults)
        defaults.set(true, forKey: AppSettings.localWorkHoursMigrationDefaultsKey)
        loadSettings()
    }

    private func persistLocalWorkHours(_ hours: WorkHours, to defaults: UserDefaults) {
        let sanitized = hours.sanitized()
        defaults.set(sanitized.startMinutes, forKey: AppSettings.localWorkStartDefaultsKey)
        defaults.set(sanitized.endMinutes, forKey: AppSettings.localWorkEndDefaultsKey)
    }

    private func rescheduleRemindersForLocalWorkdayChange() {
        guard let modelContainer else { return }
        localWorkdayRescheduleCoordinator.request {
            let service = CityReminderService(modelContainer: modelContainer)
            return await service.rescheduleRemindersForWorkdayChanges(
                localWorkdayChanged: true
            )
        } completion: { [weak self] report in
            guard let self else { return }
            if report.hasFailures {
                reminderSyncMessage = String(
                    format: String(localized: "reminder.sync.failed"),
                    report.failures.count
                )
            }
        }
    }

    /// 切换当前城市：从城市库选择后更新时区、名称（我的工作时间全局维护）
    func switchCurrentCity(_ city: CitySuggestion) {
        var newSettings = settings
        newSettings.currentCityTimezoneId = city.timezoneId
        newSettings.currentCityName = city.cityName
        newSettings.currentCityEn = city.cityEn
        updateSettings(newSettings)
    }

    /// 设备时区是合法的本地时间基准，不代表任何具体城市。
    func useDeviceTimezoneForCurrentLocation() {
        var newSettings = settings
        newSettings.currentCityTimezoneId = nil
        newSettings.currentCityName = nil
        newSettings.currentCityEn = nil
        updateSettings(newSettings)
    }

    var colorScheme: ColorScheme? {
        switch settings.themeMode {
        case .system:
            return nil
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }

    private static func loadColor(forKey key: String) -> ThemeColor? {
        guard let components = UserDefaults.standard.string(forKey: key) else { return nil }
        let values = components.split(separator: ",").compactMap { Double($0) }
        guard values.count == 4 else { return nil }
        return ThemeColor(red: values[0], green: values[1], blue: values[2], opacity: values[3])
    }

    private static func saveColor(_ color: ThemeColor?, forKey key: String) {
        guard let color else {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }

        let components = [
            String(color.red),
            String(color.green),
            String(color.blue),
            String(color.opacity)
        ].joined(separator: ",")
        UserDefaults.standard.set(components, forKey: key)
    }

    private static func loadBackgroundPhoto(forKey key: String) -> ThemeBackgroundPhoto? {
        guard let rawValue = UserDefaults.standard.object(forKey: key) as? Int else {
            return nil
        }
        return ThemeBackgroundPhoto(rawValue: rawValue)
    }

    private static func saveBackgroundPhoto(_ photo: ThemeBackgroundPhoto?, forKey key: String) {
        if let photo {
            UserDefaults.standard.set(photo.rawValue, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private static func loadAccentColor(forKey key: String) -> ThemeAccentColor? {
        guard let rawValue = UserDefaults.standard.object(forKey: key) as? Int else { return nil }
        return ThemeAccentColor(rawValue: rawValue)
    }

    private static func saveAccentColor(_ accentColor: ThemeAccentColor?, forKey key: String) {
        guard let accentColor else {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }

        UserDefaults.standard.set(accentColor.rawValue, forKey: key)
    }

}

/// 将高频工作周修改合并为一个串行任务；执行期间收到新请求时，会在结束后按最新配置再执行一次。
@MainActor
final class ReminderRescheduleCoordinator {
    private var requestedGeneration = 0
    private var worker: Task<Void, Never>?

    func request(
        operation: @escaping @MainActor @Sendable () async -> ReminderSchedulingReport,
        completion: @escaping @MainActor @Sendable (ReminderSchedulingReport) -> Void
    ) {
        requestedGeneration += 1
        guard worker == nil else { return }

        worker = Task { @MainActor [weak self] in
            guard let self else { return }
            var finalReport = ReminderSchedulingReport()
            while true {
                let generation = requestedGeneration
                finalReport = await operation()
                if generation == requestedGeneration {
                    break
                }
            }
            worker = nil
            completion(finalReport)
        }
    }
}
