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
    /// 常用参与者组合的数据仓储。
    let meetingParticipantGroupRepository: MeetingParticipantGroupRepository?
    /// 持久化数据库无法打开时禁止继续使用临时内存库，避免新增数据静默丢失。
    let isUsingEphemeralStore: Bool
    /// 当前进程是否已启用 iCloud 数据同步能力。
    let isUsingCloudStore: Bool
    let cloudDataSyncService: CloudDataSyncService?
    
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
    private let cloudSettingsSynchronizer = CloudSettingsSynchronizer.shared
    private var cloudSettingsObserver: AnyCancellable?
    private static let reminderAffectingCloudSettingKeys: Set<String> = [
        "settings_use24Hour",
        AppSettings.localWorkdayDefaultsKey,
        AppSettings.localWorkStartDefaultsKey,
        AppSettings.localWorkEndDefaultsKey,
        ReminderSoundPreferences.defaultSoundKey
    ]
    private static let cloudSettingKeys: Set<String> = [
        "settings_use24Hour",
        "settings_themeMode",
        AppSettings.localWorkdayDefaultsKey,
        AppSettings.localWorkStartDefaultsKey,
        AppSettings.localWorkEndDefaultsKey,
        "settings_custom_widget_accent",
        "settings_custom_widget_custom_accent",
        "settings_custom_widget_background",
        "settings_custom_widget_background_photo",
        ReminderSoundPreferences.defaultSoundKey
    ]
    private let localWorkdayRescheduleCoordinator = ReminderRescheduleCoordinator()
    private let currentLocationStore = CurrentLocationStore()
    private var lastObservedSystemTimezoneId = TimeZone.autoupdatingCurrent.identifier
    /// 城市快照的内存提供者。Widget 必须复用已提交快照，不能再次查询数据库。
    var citySnapshotProvider: (() -> [CityRecordSnapshot])?

    init() {
        let schema = Schema(versionedSchema: AppStoreSchemaV7.self)
        let storeURL = backupService.storeURL
        let migrationCompleted = UserDefaults.standard.bool(
            forKey: CloudSyncConfiguration.storeMigrationCompletedKey
        )
        if !migrationCompleted {
            do {
                _ = try backupService.createBackup(
                    for: storeURL,
                    keepCount: 3,
                    schemaVersion: AppStoreSchemaV5.versionIdentifier
                )
            } catch {
                logger.error(
                    "iCloud 同步迁移前备份失败: \(error.localizedDescription)"
                )
            }
        }

        var resolvedContainer: ModelContainer?
        var recoveredStoreAfterFailure = false
        var cloudStoreActive = false

        func makeStoreContainer() throws -> ModelContainer {
            let config = ModelConfiguration(
                "OffTime",
                schema: schema,
                url: storeURL,
                allowsSave: true,
                cloudKitDatabase: .none
            )
            return try ModelContainer(
                for: schema,
                migrationPlan: AppStoreMigrationPlan.self,
                configurations: [config]
            )
        }

        func makeLocalContainer() throws -> ModelContainer {
            let config = ModelConfiguration(
                schema: schema,
                url: storeURL,
                cloudKitDatabase: .none
            )
            return try ModelContainer(
                for: schema,
                migrationPlan: AppStoreMigrationPlan.self,
                configurations: [config]
            )
        }

        do {
            resolvedContainer = try makeStoreContainer()
            cloudStoreActive = true
        } catch let cloudError {
            logger.error(
                "SwiftData 本地存储打开失败: \(cloudError.localizedDescription)"
            )

            do {
                resolvedContainer = try makeLocalContainer()
                logger.info(
                    "iCloud 暂不可用，使用同一本地库继续运行"
                )
            } catch let localError {
                logger.error(
                    "本地回退也失败: \(localError.localizedDescription)"
                )

                if !migrationCompleted,
                   let backup = backupService.latestBackup(for: storeURL) {
                    do {
                        try backupService.validateBackupForRestore(
                            backup,
                            for: storeURL
                        )
                        try backupService.restore(backup, to: storeURL)
                        do {
                            resolvedContainer = try makeStoreContainer()
                            cloudStoreActive = true
                        } catch {
                            resolvedContainer = try makeLocalContainer()
                            cloudStoreActive = false
                        }
                        recoveredStoreAfterFailure = true
                        logger.info("已恢复数据库备份: \(backup.lastPathComponent, privacy: .public)")
                    } catch {
                        logger.error(
                            "迁移备份 \(backup.lastPathComponent, privacy: .public) 不可用: \(error.localizedDescription)"
                        )
                    }
                }
            }
        }

        if resolvedContainer != nil {
            UserDefaults.standard.set(
                true,
                forKey: CloudSyncConfiguration.storeMigrationCompletedKey
            )
        }
        modelContainer = resolvedContainer
        if let resolvedContainer {
            cityRepository = CityRepository(modelContainer: resolvedContainer)
            meetingParticipantGroupRepository =
                MeetingParticipantGroupRepository(modelContainer: resolvedContainer)
            cloudDataSyncService = CloudDataSyncService(
                modelContainer: resolvedContainer,
                resetLocalSyncLedger: recoveredStoreAfterFailure
            )
        } else {
            cityRepository = nil
            meetingParticipantGroupRepository = nil
            cloudDataSyncService = nil
        }
        isUsingEphemeralStore = false
        isUsingCloudStore = cloudStoreActive
        storageRecoveryMessage = recoveredStoreAfterFailure
            ? String(localized: "storage.recovered.message")
            : nil
        // 立即注入 CityService，确保任何后续调用都能访问 ModelContext
        if let resolvedContainer {
            CityService.shared.configure(modelContainer: resolvedContainer)
        }
        // 首帧渲染前同步读取引导状态，避免非新用户进入 App 时引导页一闪而过
        loadOnboardingState()
        cloudSettingsObserver = NotificationCenter.default.publisher(
            for: .cloudSettingsDidChangeExternally
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] notification in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let changedKeys = notification.userInfo?[
                    CloudSettingsSynchronizer
                        .changedLocalKeysUserInfoKey
                ] as? Set<String>
                let shouldReloadSettings = changedKeys.map {
                    !$0.isDisjoint(
                        with: Self.cloudSettingKeys
                    )
                } ?? true
                let shouldResyncReminders = changedKeys.map {
                    !$0.isDisjoint(
                        with: Self.reminderAffectingCloudSettingKeys
                    )
                } ?? true

                if shouldReloadSettings {
                    self.loadSettings()
                    self.publishWidgetSnapshot()
                }
                if shouldResyncReminders {
                    _ = await self.synchronizeReminders(
                        isProUnlocked: ProAccessService.shared.isUnlocked
                    )
                }
            }
        }
    }

    /// App 启动后调用：加载引导状态与设置
    func setup() {
        loadOnboardingState()
        cloudSettingsSynchronizer.prepareAtLaunch()
        cloudDataSyncService?.start()
        guard !isUsingEphemeralStore, modelContainer != nil else { return }
        loadSettings()
    }

    func synchronizeCloudData() async {
        await cloudDataSyncService?.synchronizeForForeground()
    }

    func refreshICloudSyncStatus() async {
        await cloudDataSyncService?.synchronizeManually()
    }

    /// 系统时区或系统时间发生显著变化时，主动触发视图与 Widget 重新解析“系统时区”。
    func handleSystemClockChange() {
        lastObservedSystemTimezoneId = TimeZone.autoupdatingCurrent.identifier
        currentDate = Date()
        loadSettings()
        if onboardingCompleted {
            publishWidgetSnapshot()
        }
    }

    /// 进程挂起期间系统时区变化时，通知不保证补发；回到前台时主动比较。
    func reconcileSystemClockOnActivation() {
        guard lastObservedSystemTimezoneId != TimeZone.autoupdatingCurrent.identifier else {
            return
        }
        handleSystemClockChange()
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
        await removeLegacySystemCalendarRecords()
        let reminderService = CityReminderService(
            modelContainer: modelContainer,
            isProUnlocked: { isProUnlocked }
        )
        let report = await reminderService.synchronize()
        await MeetingReminderService.shared.rescheduleAll(in: modelContainer)
        if report.hasFailures {
            reminderSyncMessage = LocalizedCountText.message(
                singularKey: "reminder.sync.failed.one",
                pluralKey: "reminder.sync.failed.many",
                count: report.failures.count
            )
        }
        return report
    }

    /// 旧版本曾保存系统日历交接记录；现在改由系统日历完整管理，不再保留应用内副本。
    private func removeLegacySystemCalendarRecords() async {
        guard !isUsingEphemeralStore, let modelContainer else { return }
        MeetingCalendarService.clearLegacyTrackingData()
        let context = modelContainer.mainContext
        guard let meetings = try? context.fetch(FetchDescriptor<MeetingModel>()) else {
            return
        }
        let legacyMeetings = meetings.filter {
            $0.scheduleSource == .systemCalendar
        }
        guard !legacyMeetings.isEmpty else { return }

        for meeting in legacyMeetings {
            await MeetingReminderService.shared.cancel(for: meeting.id)
            await MeetingLiveActivityService.shared.end(for: meeting.id)
            context.delete(meeting)
        }

        do {
            try context.save()
        } catch {
            context.rollback()
            logger.error(
                "清理旧系统日历交接记录失败: \(error.localizedDescription)"
            )
        }
    }

    /// 回前台时更新仍存在的锁屏倒计时；不会自动创建新的 Live Activity。
    func synchronizeLiveActivities() async {
        guard !isUsingEphemeralStore, let modelContainer else { return }
        let context = modelContainer.mainContext
        guard let meetings = try? context.fetch(FetchDescriptor<MeetingModel>()) else {
            return
        }
        await MeetingLiveActivityService.shared.reconcile(meetings: meetings)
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
        let currentLocation = currentLocationStore.load()
        let currentCityTimezoneId: String?
        let currentCityName: String?
        let currentCityEn: String?
        switch currentLocation {
        case .systemTimezone:
            currentCityTimezoneId = nil
            currentCityName = nil
            currentCityEn = nil
        case .city(let name, let en, let timezoneId):
            currentCityTimezoneId = timezoneId
            currentCityName = name
            currentCityEn = en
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
            currentCityName: currentCityName,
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
        guard let storedLocation = currentLocationStore.save(newSettings.storedCurrentLocation) else {
            return
        }
        var sanitizedSettings = newSettings
        sanitizedSettings.applyCurrentLocation(storedLocation)

        let localWorkdaysChanged = settings.localWorkdays != newSettings.localWorkdays
        UserDefaults.standard.set(sanitizedSettings.use24Hour, forKey: "settings_use24Hour")
        UserDefaults.standard.set(sanitizedSettings.themeMode.rawValue, forKey: "settings_themeMode")
        Self.saveAccentColor(sanitizedSettings.widgetCustomTheme.accentColor, forKey: "settings_custom_widget_accent")
        Self.saveColor(sanitizedSettings.widgetCustomTheme.customAccentColor, forKey: "settings_custom_widget_custom_accent")
        Self.saveColor(sanitizedSettings.widgetCustomTheme.backgroundColor, forKey: "settings_custom_widget_background")
        Self.saveBackgroundPhoto(
            sanitizedSettings.widgetCustomTheme.backgroundPhoto,
            forKey: "settings_custom_widget_background_photo"
        )
        UserDefaults.standard.set(
            sanitizedSettings.localWorkdays.rawValue,
            forKey: AppSettings.localWorkdayDefaultsKey
        )
        UserDefaults.standard.set(
            sanitizedSettings.localWorkHours.startMinutes,
            forKey: AppSettings.localWorkStartDefaultsKey
        )
        UserDefaults.standard.set(
            sanitizedSettings.localWorkHours.endMinutes,
            forKey: AppSettings.localWorkEndDefaultsKey
        )
        cloudSettingsSynchronizer.pushCurrentValues()
        settings = sanitizedSettings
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

        let timezoneId = settings.currentLocation.timezoneId
        let cityName = settings.currentLocation.cityNames?.name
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
        cloudSettingsSynchronizer.pushCurrentValues()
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
                reminderSyncMessage = LocalizedCountText.message(
                    singularKey: "reminder.sync.failed.one",
                    pluralKey: "reminder.sync.failed.many",
                    count: report.failures.count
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
