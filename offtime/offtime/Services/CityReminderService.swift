import Foundation
import UserNotifications
import SwiftData

extension Notification.Name {
    static let reminderStoreDidChange = Notification.Name("lt.offtime.reminderStoreDidChange")
}

protocol UserNotificationCenterProtocol {
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    func add(_ request: UNNotificationRequest) async throws
    func pendingNotificationRequests() async -> [UNNotificationRequest]
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) async
    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) async
    func notificationAuthorizationStatus() async -> UNAuthorizationStatus
}

final class UserNotificationCenterAdapter: UserNotificationCenterProtocol {
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter? = nil) {
        self.center = center ?? .current()
    }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        try await center.requestAuthorization(options: options)
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await center.add(request)
    }

    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        await center.pendingNotificationRequests()
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) async {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) async {
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    func notificationAuthorizationStatus() async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }
}

nonisolated enum CityReminderError: LocalizedError, Equatable, Sendable {
    case authorizationDenied
    case invalidTimezone
    case invalidTime
    case noCommonWorkday
    case persistenceFailed
    case notificationLimitReached

    var errorDescription: String? {
        switch self {
        case .authorizationDenied:
            return String(localized: "city.reminder.error.authorization")
        case .invalidTimezone:
            return String(localized: "city.reminder.error.timezone")
        case .invalidTime:
            return String(localized: "city.reminder.error.invalid-time")
        case .noCommonWorkday:
            return String(localized: "city.reminder.error.no-common-workday")
        case .persistenceFailed:
            return String(localized: "city.reminder.error.persistence")
        case .notificationLimitReached:
            return String(localized: "city.reminder.error.notification-limit")
        }
    }
}

/// 一次提醒调度/同步的结果，用于把失败反馈到 UI。
nonisolated struct ReminderSchedulingReport: Sendable {
    var scheduledCount = 0
    var failures: [String] = []
    var noCommonWorkdayCount = 0
    var skippedForAuthorization = false

    var hasFailures: Bool { !failures.isEmpty }
}

nonisolated struct CityReminderGroup: Identifiable, Equatable, Sendable {
    let id: String
    let cityID: UUID
    let cityName: String
    /// 固定触发时区（添加提醒时的当前城市）
    let timezoneId: String
    let hour: Int
    let minute: Int
    var weekdayPolicy: CityReminderWeekdayPolicy
    /// 目标城市时区与对应时刻（用于展示与通知正文）
    let targetTimezoneId: String
    let targetHour: Int
    let targetMinute: Int
    var isPaused: Bool = false
    var triggerCityName: String? = nil
    var triggerCityEn: String? = nil

    /// 本地触发时刻（距离当天 00:00 的分钟数）。
    var triggerMinutes: Int {
        hour * MinuteTime.minutesPerHour + minute
    }

    /// 目标城市对应时刻（距离当天 00:00 的分钟数）。
    var targetMinutes: Int {
        targetHour * MinuteTime.minutesPerHour + targetMinute
    }
}

enum CityReminderScheduler {
    private static let weekdayRange = 1...7
    private static let maxSearchDays = 21

    /// 指定本地自然日内的墙上时刻。夏令时跳过的不存在时刻返回 nil。
    static func sameDayOccurrence(
        on date: Date,
        timezoneId: String,
        hour: Int,
        minute: Int
    ) -> Date? {
        guard let timezone = TimeZone(identifier: timezoneId) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        guard let dayStart = calendar.dateInterval(of: .day, for: date)?.start else {
            return nil
        }
        return MinuteTime.date(
            on: dayStart,
            minuteOfDay: hour * MinuteTime.minutesPerHour + minute,
            calendar: calendar
        )
    }

    static func nextOccurrence(
        after date: Date,
        timezoneId: String,
        hour: Int,
        minute: Int,
        targetTimezoneId: String,
        localWorkdays: Workweek = .default,
        targetWorkdays: Workweek = .default,
        weekdayPolicy: CityReminderWeekdayPolicy
    ) -> Date? {
        guard let timezone = TimeZone(identifier: timezoneId) else {
            return nil
        }
        if weekdayPolicy.includesTargetCity,
           TimeZone(identifier: targetTimezoneId) == nil {
            return nil
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone

        guard let todayStart = calendar.dateInterval(of: .day, for: date)?.start else {
            return nil
        }
        let minuteOfDay = hour * MinuteTime.minutesPerHour + minute

        for dayOffset in 0..<maxSearchDays {
            guard let localDay = calendar.date(byAdding: .day, value: dayOffset, to: todayStart),
                  let occurrence = MinuteTime.date(
                      on: localDay,
                      minuteOfDay: minuteOfDay,
                      calendar: calendar
                  ),
                  occurrence > date else {
                continue
            }

            if !weekdayPolicy.requiresWeekdayFiltering || isAllowedOccurrence(
                at: occurrence,
                timezoneId: timezoneId,
                targetTimezoneId: targetTimezoneId,
                localWorkdays: localWorkdays,
                targetWorkdays: targetWorkdays,
                weekdayPolicy: weekdayPolicy
            ) {
                return occurrence
            }
        }

        return nil
    }

    /// 按重复规则判断某个具体触发时刻是否应发送提醒。
    static func isAllowedOccurrence(
        at date: Date,
        timezoneId: String,
        targetTimezoneId: String,
        localWorkdays: Workweek = .default,
        targetWorkdays: Workweek = .default,
        weekdayPolicy: CityReminderWeekdayPolicy
    ) -> Bool {
        switch weekdayPolicy {
        case .everyDay:
            return true
        case .bothCities:
            guard let currentCityIsRestDay = isRestDay(
                at: date,
                timezoneId: timezoneId,
                workdays: localWorkdays
            ), let targetCityIsRestDay = isRestDay(
                at: date,
                timezoneId: targetTimezoneId,
                workdays: targetWorkdays
            ) else {
                return false
            }
            return !currentCityIsRestDay && !targetCityIsRestDay
        case .currentCity:
            guard let currentCityIsRestDay = isRestDay(
                at: date,
                timezoneId: timezoneId,
                workdays: localWorkdays
            ) else {
                return false
            }
            return !currentCityIsRestDay
        case .targetCity:
            guard let targetCityIsRestDay = isRestDay(
                at: date,
                timezoneId: targetTimezoneId,
                workdays: targetWorkdays
            ) else {
                return false
            }
            return !targetCityIsRestDay
        }
    }

    static func isRestDay(
        at date: Date,
        timezoneId: String,
        workdays: Workweek
    ) -> Bool? {
        guard let timezone = TimeZone(identifier: timezoneId) else {
            return nil
        }
        return workdays.isRestDay(date: date, timeZone: timezone)
    }

    /// 计算可以注册为每周重复通知的本地星期。
    /// 目标城市的星期由本地触发时刻换算得出，因此单城市规则也可能映射到下一天。
    static func repeatWeekdays(
        after date: Date,
        timezoneId: String,
        hour: Int,
        minute: Int,
        targetTimezoneId: String,
        localWorkdays: Workweek = .default,
        targetWorkdays: Workweek = .default,
        weekdayPolicy: CityReminderWeekdayPolicy
    ) -> [Int] {
        guard weekdayPolicy.requiresWeekdayFiltering,
              let timezone = TimeZone(identifier: timezoneId) else {
            return []
        }
        if weekdayPolicy.includesTargetCity,
           TimeZone(identifier: targetTimezoneId) == nil {
            return []
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        guard let todayStart = calendar.dateInterval(of: .day, for: date)?.start else {
            return []
        }
        let minuteOfDay = hour * MinuteTime.minutesPerHour + minute
        var firstOccurrenceByWeekday: [Int: Date] = [:]

        for dayOffset in 0..<maxSearchDays {
            guard let localDay = calendar.date(byAdding: .day, value: dayOffset, to: todayStart),
                  let occurrence = MinuteTime.date(
                      on: localDay,
                      minuteOfDay: minuteOfDay,
                      calendar: calendar
                  ),
                  occurrence > date else {
                continue
            }
            let weekday = calendar.component(.weekday, from: occurrence)
            if firstOccurrenceByWeekday[weekday] == nil {
                firstOccurrenceByWeekday[weekday] = occurrence
            }
        }

        return weekdayRange.compactMap { weekday in
            guard let occurrence = firstOccurrenceByWeekday[weekday] else {
                return nil
            }
            return isAllowedOccurrence(
                at: occurrence,
                timezoneId: timezoneId,
                targetTimezoneId: targetTimezoneId,
                localWorkdays: localWorkdays,
                targetWorkdays: targetWorkdays,
                weekdayPolicy: weekdayPolicy
            ) ? weekday : nil
        }
    }

    static func triggerComponents(
        hour: Int,
        minute: Int,
        timezoneId: String,
        weekday: Int? = nil
    ) -> DateComponents? {
        guard let timezone = TimeZone(identifier: timezoneId) else {
            return nil
        }

        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        components.timeZone = timezone
        if let weekday {
            components.weekday = weekday
        }
        return components
    }
}

@MainActor
final class CityReminderService {
    private static let scheduleVersion = 10
    /// 为会议提醒预留配额，避免城市提醒占满系统允许的待发通知。
    private static let maxCityNotificationRequests = 48
    private static let notificationQueue = SerialAsyncQueue()
    private static var localizationIdentifier: String {
        Bundle.main.preferredLocalizations.first ?? "en"
    }

    private let notificationCenter: UserNotificationCenterProtocol
    private let modelContainer: ModelContainer?
    private let now: () -> Date
    private let soundProvider: ReminderSoundProviding
    private let defaultSound: @MainActor () -> ReminderSound
    private let isProUnlocked: @MainActor () -> Bool
    private let localWorkdaysProvider: () -> Workweek

    init(
        notificationCenter: UserNotificationCenterProtocol? = nil,
        modelContainer: ModelContainer? = nil,
        now: @escaping () -> Date = { Date() },
        soundProvider: ReminderSoundProviding = BuiltInReminderSoundProvider(),
        defaultSound: (@MainActor () -> ReminderSound)? = nil,
        isProUnlocked: (@MainActor () -> Bool)? = nil,
        localWorkdays: (() -> Workweek)? = nil
    ) {
        self.notificationCenter = notificationCenter ?? UserNotificationCenterAdapter()
        self.modelContainer = modelContainer
        self.now = now
        self.soundProvider = soundProvider
        self.localWorkdaysProvider = localWorkdays ?? { AppSettings.storedLocalWorkdays }
        let resolvedProAccess = isProUnlocked ?? { ProAccessService.shared.isUnlocked }
        self.isProUnlocked = resolvedProAccess
        self.defaultSound = defaultSound ?? {
            ReminderSoundPreferences.resolvedDefault(
                isProUnlocked: resolvedProAccess()
            )
        }
    }

    func isNotificationDeliveryAvailable() async -> Bool {
        let status = await notificationCenter.notificationAuthorizationStatus()
        return Self.canDeliverNotifications(for: status)
    }

    static func canDeliverNotifications(for status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined, .denied:
            return false
        @unknown default:
            return false
        }
    }

    @discardableResult
    func addReminder(
        cityID: UUID,
        cityName: String,
        timezoneId: String,
        hour: Int,
        minute: Int,
        weekdayPolicy: CityReminderWeekdayPolicy,
        targetTimezoneId: String,
        targetHour: Int,
        targetMinute: Int,
        triggerCityName: String? = nil,
        triggerCityEn: String? = nil
    ) async throws -> CityReminderGroup {
        try await serialized {
            try await self.addReminderTransaction(
                cityID: cityID,
                cityName: cityName,
                timezoneId: timezoneId,
                hour: hour,
                minute: minute,
                weekdayPolicy: weekdayPolicy,
                targetTimezoneId: targetTimezoneId,
                targetHour: targetHour,
                targetMinute: targetMinute,
                triggerCityName: triggerCityName,
                triggerCityEn: triggerCityEn
            )
        }
    }

    private func addReminderTransaction(
        cityID: UUID,
        cityName: String,
        timezoneId: String,
        hour: Int,
        minute: Int,
        weekdayPolicy: CityReminderWeekdayPolicy,
        targetTimezoneId: String,
        targetHour: Int,
        targetMinute: Int,
        triggerCityName: String?,
        triggerCityEn: String?
    ) async throws -> CityReminderGroup {
        guard MinuteTime.isValidClockTime(hour: hour, minute: minute),
              MinuteTime.isValidClockTime(hour: targetHour, minute: targetMinute) else {
            throw CityReminderError.invalidTime
        }
        guard TimeZone(identifier: timezoneId) != nil,
              TimeZone(identifier: targetTimezoneId) != nil else {
            throw CityReminderError.invalidTimezone
        }

        let reminderID = UUID().uuidString
        let group = CityReminderGroup(
            id: reminderID,
            cityID: cityID,
            cityName: cityName,
            timezoneId: timezoneId,
            hour: hour,
            minute: minute,
            weekdayPolicy: weekdayPolicy,
            targetTimezoneId: targetTimezoneId,
            targetHour: targetHour,
            targetMinute: targetMinute,
            triggerCityName: triggerCityName,
            triggerCityEn: triggerCityEn
        )

        try await ensureNotificationCapacity(for: group)
        try await schedule(group)
        do {
            try upsert(group)
        } catch {
            await cancelScheduledNotifications(for: group.id)
            throw error
        }
        NotificationCenter.default.post(name: .reminderStoreDidChange, object: nil)
        return group
    }

    func reminders(for cityID: UUID) async throws -> [CityReminderGroup] {
        let id = cityID
        var fetch = FetchDescriptor<ReminderModel>(
            predicate: #Predicate { $0.cityID == id },
            sortBy: [SortDescriptor(\.hour), SortDescriptor(\.minute), SortDescriptor(\.id)]
        )
        fetch.fetchLimit = 64
        return try fetchModels(fetch).map { $0.toGroup() }
    }

    /// 获取所有城市的提醒列表
    func allReminders() async throws -> [CityReminderGroup] {
        let fetch = FetchDescriptor<ReminderModel>(
            sortBy: [SortDescriptor(\.hour), SortDescriptor(\.minute), SortDescriptor(\.cityName), SortDescriptor(\.id)]
        )
        return try fetchModels(fetch).map { $0.toGroup() }
    }

    func removeReminder(id: String) async throws {
        try await serialized {
            try await self.removeReminderTransaction(id: id)
        }
    }

    private func removeReminderTransaction(id: String) async throws {
        let existing = try reminderModel(withID: id)
        if let existing {
            try deleteModels(withIDs: [existing.id])
        }
        await cancelScheduledNotifications(for: id)
        NotificationCenter.default.post(name: .reminderStoreDidChange, object: nil)
    }

    func deleteReminders(cityID: UUID) async throws {
        try await serialized {
            try await self.deleteRemindersTransaction(cityIDs: [cityID])
        }
    }

    /// 批量删除多个城市的提醒，统一保存并只发一次变更通知。
    func deleteReminders(cityIDs: [UUID]) async throws {
        try await serialized {
            try await self.deleteRemindersTransaction(cityIDs: cityIDs)
        }
    }

    private func deleteRemindersTransaction(cityIDs: [UUID]) async throws {
        let uniqueCityIDs = Set(cityIDs)
        guard !uniqueCityIDs.isEmpty else { return }

        var reminders: [ReminderModel] = []
        for cityID in uniqueCityIDs {
            let idToFind = cityID
            let fetch = FetchDescriptor<ReminderModel>(
                predicate: #Predicate { $0.cityID == idToFind }
            )
            reminders.append(contentsOf: try fetchModels(fetch))
        }
        guard !reminders.isEmpty else { return }

        try deleteModels(withIDs: Set(reminders.map(\.id)))
        for reminder in reminders {
            await cancelScheduledNotifications(for: reminder.id.uuidString)
        }
        NotificationCenter.default.post(name: .reminderStoreDidChange, object: nil)
    }

    private func serialized<T: Sendable>(
        _ operation: @escaping @MainActor @Sendable () async throws -> T
    ) async throws -> T {
        try await Self.notificationQueue.runThrowing {
            @MainActor in
            try await operation()
        }
    }

    private func serializedNonThrowing<T: Sendable>(
        _ operation: @escaping @MainActor @Sendable () async -> T
    ) async -> T {
        await Self.notificationQueue.run {
            @MainActor in
            await operation()
        }
    }

    /// 启动时同步两套存储：
    /// 1. 把旧版本仅存在于通知中心的提醒迁移到 SwiftData。
    /// 2. 恢复被用户或系统删除的待发通知。
    /// 3. 清理城市已经不存在后的孤立提醒。
    @discardableResult
    func synchronize() async -> ReminderSchedulingReport {
        await serializedNonThrowing {
            await self.synchronizeTransaction()
        }
    }

    private func synchronizeTransaction() async -> ReminderSchedulingReport {
        var report = ReminderSchedulingReport()
        let requests = await notificationCenter.pendingNotificationRequests()
        let pendingGroups = requests.compactMap(Self.group(from:))
        for group in pendingGroups where (try? reminderModel(withID: group.id)) == nil {
            do {
                try upsert(group)
            } catch {
                report.failures.append(error.localizedDescription)
            }
        }

        let reminders: [CityReminderGroup]
        do {
            reminders = try await allReminders()
        } catch {
            report.failures.append(error.localizedDescription)
            return report
        }
        for reminder in reminders where reminder.isPaused {
            let hasPendingRequests = requests.contains {
                $0.identifier.hasPrefix("\(reminder.id)-")
            }
            if hasPendingRequests {
                await cancelPendingNotifications(for: reminder.id)
            }
        }

        let authorizationStatus = await notificationCenter.notificationAuthorizationStatus()
        guard Self.canDeliverNotifications(for: authorizationStatus) else {
            do {
                try await cleanupOrphanedReminders()
            } catch {
                report.failures.append(error.localizedDescription)
            }
            report.skippedForAuthorization = true
            return report
        }

        let referenceDate = now()
        for reminder in reminders where !reminder.isPaused {
            let expectedIdentifiers = Set(
                scheduledNotificationIdentifiers(for: reminder, after: referenceDate)
            )
            let expectedSound = resolvedSound()
            let expectedSoundFingerprint = soundProvider.fingerprint(for: expectedSound)
            let expectedBody = notificationBody(
                targetTimezoneId: reminder.targetTimezoneId,
                targetDate: nextOccurrence(for: reminder, after: referenceDate),
                fallbackHour: reminder.targetHour,
                fallbackMinute: reminder.targetMinute
            )
            let expectedTitle = notificationTitle(for: reminder)
            let reminderRequests = requests.filter {
                $0.identifier.hasPrefix("\(reminder.id)-")
            }
            let scheduledIdentifiers = Set(reminderRequests.map(\.identifier))
            let needsContentRefresh = reminderRequests.contains {
                ($0.content.userInfo["scheduleVersion"] as? Int) != Self.scheduleVersion
                    || ($0.content.userInfo["localization"] as? String) != Self.localizationIdentifier
                    || ($0.content.userInfo["reminderSoundFingerprint"] as? String)
                        != expectedSoundFingerprint
                    || $0.content.title != expectedTitle
                    || $0.content.body != expectedBody
            }
            if expectedIdentifiers != scheduledIdentifiers || needsContentRefresh {
                do {
                    try await schedule(reminder, requestAuthorization: false)
                    report.scheduledCount += 1
                } catch {
                    await cancelScheduleIfRuleInvalid(error, reminderID: reminder.id)
                    record(error, in: &report)
                }
            }
        }

        do {
            try await cleanupOrphanedReminders()
        } catch {
            report.failures.append(error.localizedDescription)
        }
        return report
    }

    /// 单条城市记录改动称呼后，仅重排该记录下启用中的提醒，确保通知标题同步更新。
    @discardableResult
    func rescheduleReminders(
        for cityID: UUID,
        notificationTitle: String
    ) async -> ReminderSchedulingReport {
        await serializedNonThrowing {
            await self.rescheduleRemindersForCityTransaction(
                cityID: cityID,
                notificationTitle: notificationTitle
            )
        }
    }

    private func rescheduleRemindersForCityTransaction(
        cityID: UUID,
        notificationTitle: String
    ) async -> ReminderSchedulingReport {
        var report = ReminderSchedulingReport()
        guard await isNotificationDeliveryAvailable() else {
            report.skippedForAuthorization = true
            return report
        }

        let reminders: [CityReminderGroup]
        do {
            reminders = try await allReminders()
        } catch {
            report.failures.append(error.localizedDescription)
            return report
        }

        for reminder in reminders where reminder.cityID == cityID && !reminder.isPaused {
            do {
                try await schedule(
                    reminder,
                    notificationTitle: notificationTitle,
                    requestAuthorization: false
                )
                report.scheduledCount += 1
            } catch {
                await cancelScheduleIfRuleInvalid(error, reminderID: reminder.id)
                record(error, in: &report)
            }
        }
        return report
    }

    /// 更新提醒重复方式，并按新规则重建通知。
    func updateReminderPolicy(id: String, weekdayPolicy: CityReminderWeekdayPolicy) async throws {
        try await serialized {
            try await self.updateReminderPolicyTransaction(
                id: id,
                weekdayPolicy: weekdayPolicy
            )
        }
    }

    private func updateReminderPolicyTransaction(
        id: String,
        weekdayPolicy: CityReminderWeekdayPolicy
    ) async throws {
        guard var reminder = try await allReminders().first(where: { $0.id == id }),
              reminder.weekdayPolicy != weekdayPolicy else {
            return
        }

        let originalReminder = reminder
        reminder.weekdayPolicy = weekdayPolicy
        var didScheduleNewPolicy = false
        do {
            try await ensureNotificationCapacity(for: reminder)
            if !reminder.isPaused {
                try await schedule(reminder, requestAuthorization: false)
                didScheduleNewPolicy = true
            }
            try upsert(reminder)
        } catch {
            if didScheduleNewPolicy, !originalReminder.isPaused {
                try? await schedule(originalReminder, requestAuthorization: false)
            }
            throw error
        }
        NotificationCenter.default.post(name: .reminderStoreDidChange, object: nil)
    }

    /// 全局提醒音效改变后，重建所有启用中的提醒通知。
    @discardableResult
    func rescheduleRemindersForSoundChange() async -> ReminderSchedulingReport {
        await serializedNonThrowing {
            await self.rescheduleRemindersForSoundChangeTransaction()
        }
    }

    private func rescheduleRemindersForSoundChangeTransaction() async -> ReminderSchedulingReport {
        var report = ReminderSchedulingReport()
        guard await isNotificationDeliveryAvailable() else {
            report.skippedForAuthorization = true
            return report
        }

        let reminders: [CityReminderGroup]
        do {
            reminders = try await allReminders()
        } catch {
            report.failures.append(error.localizedDescription)
            return report
        }
        for reminder in reminders where !reminder.isPaused {
            do {
                try await schedule(reminder, requestAuthorization: false)
                report.scheduledCount += 1
            } catch {
                await cancelScheduleIfRuleInvalid(error, reminderID: reminder.id)
                record(error, in: &report)
            }
        }
        return report
    }

    /// 工作日配置变化后，只重建受影响的提醒。
    /// - Parameters:
    ///   - localWorkdayChanged: 当前城市全局工作日是否变化。
    ///   - targetCityID: 工作周发生变化的目标城市；nil 表示没有目标城市变化。
    @discardableResult
    func rescheduleRemindersForWorkdayChanges(
        localWorkdayChanged: Bool = false,
        targetCityID: UUID? = nil
    ) async -> ReminderSchedulingReport {
        await serializedNonThrowing {
            await self.rescheduleRemindersForWorkdayChangesTransaction(
                localWorkdayChanged: localWorkdayChanged,
                targetCityID: targetCityID
            )
        }
    }

    private func rescheduleRemindersForWorkdayChangesTransaction(
        localWorkdayChanged: Bool,
        targetCityID: UUID?
    ) async -> ReminderSchedulingReport {
        var report = ReminderSchedulingReport()
        guard localWorkdayChanged || targetCityID != nil else { return report }
        guard await isNotificationDeliveryAvailable() else {
            report.skippedForAuthorization = true
            return report
        }

        let reminders: [CityReminderGroup]
        do {
            reminders = try await allReminders()
        } catch {
            report.failures.append(error.localizedDescription)
            return report
        }
        let affectedReminders = reminders.filter { reminder in
            guard !reminder.isPaused else { return false }
            let localAffected = localWorkdayChanged
                && reminder.weekdayPolicy.includesCurrentCity
            let targetAffected = targetCityID.map {
                reminder.cityID == $0 && reminder.weekdayPolicy.includesTargetCity
            } ?? false
            return localAffected || targetAffected
        }

        for reminder in affectedReminders {
            do {
                try await schedule(reminder, requestAuthorization: false)
                report.scheduledCount += 1
            } catch {
                await cancelScheduleIfRuleInvalid(error, reminderID: reminder.id)
                record(error, in: &report)
            }
        }
        return report
    }

    /// 暂停或恢复单条提醒。暂停时撤销待发通知，恢复时按原规则重新排程。
    func setReminderPaused(id: String, isPaused: Bool) async throws {
        try await serialized {
            try await self.setReminderPausedTransaction(id: id, isPaused: isPaused)
        }
    }

    private func setReminderPausedTransaction(id: String, isPaused: Bool) async throws {
        guard var reminder = try await allReminders().first(where: { $0.id == id }),
              reminder.isPaused != isPaused else {
            return
        }

        if isPaused {
            reminder.isPaused = true
            try upsert(reminder)
            await cancelPendingNotifications(for: id)
        } else {
            reminder.isPaused = false
            var didSchedule = false
            do {
                try await schedule(reminder, requestAuthorization: false)
                didSchedule = true
                try upsert(reminder)
            } catch {
                if didSchedule {
                    await cancelPendingNotifications(for: id)
                }
                throw error
            }
        }
        NotificationCenter.default.post(name: .reminderStoreDidChange, object: nil)
    }

    /// 服务层统一校验音效权限，避免调用方绕过设置页直接使用 Pro 音效。
    private func resolvedSound() -> ReminderSound {
        let sound = defaultSound()
        return ReminderSoundPreferences.accessibleSound(
            for: sound,
            isProUnlocked: isProUnlocked()
        )
    }

    private func record(_ error: Error, in report: inout ReminderSchedulingReport) {
        if error as? CityReminderError == .noCommonWorkday {
            report.noCommonWorkdayCount += 1
        } else {
            report.failures.append(error.localizedDescription)
        }
    }

    private func cancelScheduleIfRuleInvalid(_ error: Error, reminderID: String) async {
        guard error as? CityReminderError == .noCommonWorkday else { return }
        await cancelPendingNotifications(for: reminderID)
    }

    // MARK: - Scheduling

    private func schedule(
        _ reminder: CityReminderGroup,
        notificationTitle titleOverride: String? = nil,
        requestAuthorization: Bool = true
    ) async throws {
        guard !reminder.isPaused else {
            await cancelPendingNotifications(for: reminder.id)
            return
        }

        guard let triggerComponents = CityReminderScheduler.triggerComponents(
            hour: reminder.hour,
            minute: reminder.minute,
            timezoneId: reminder.timezoneId
        ) else {
            throw CityReminderError.invalidTimezone
        }
        if reminder.weekdayPolicy.includesTargetCity,
           TimeZone(identifier: reminder.targetTimezoneId) == nil {
            throw CityReminderError.invalidTimezone
        }

        if requestAuthorization {
            let granted = try await notificationCenter.requestAuthorization(options: [.alert, .sound, .badge])
            guard granted else {
                throw CityReminderError.authorizationDenied
            }
        }

        let referenceDate = now()
        let nextOccurrence = nextOccurrence(for: reminder, after: referenceDate)
        let targetClock = targetClockTime(for: reminder, at: nextOccurrence)

        let content = UNMutableNotificationContent()
        content.title = titleOverride ?? notificationTitle(for: reminder)
        content.body = notificationBody(
            targetTimezoneId: reminder.targetTimezoneId,
            targetDate: nextOccurrence,
            fallbackHour: targetClock.hour,
            fallbackMinute: targetClock.minute
        )
        let sound = resolvedSound()
        content.sound = soundProvider.notificationSound(for: sound)
        content.userInfo = userInfo(
            for: reminder,
            sound: sound,
            targetHour: targetClock.hour,
            targetMinute: targetClock.minute
        )

        let weekdays: [Int?]
        if reminder.weekdayPolicy.requiresWeekdayFiltering {
            let workdays = resolvedWorkdays(for: reminder)
            let repeatDays = CityReminderScheduler.repeatWeekdays(
                after: referenceDate,
                timezoneId: reminder.timezoneId,
                hour: reminder.hour,
                minute: reminder.minute,
                targetTimezoneId: reminder.targetTimezoneId,
                localWorkdays: workdays.local,
                targetWorkdays: workdays.target,
                weekdayPolicy: reminder.weekdayPolicy
            )
            guard !repeatDays.isEmpty else {
                throw CityReminderError.noCommonWorkday
            }
            weekdays = repeatDays.map(Optional.some)
        } else {
            weekdays = [nil]
        }

        var addedIdentifiers: [String] = []
        do {
            for weekday in weekdays {
                var components = triggerComponents
                components.weekday = weekday
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
                let weekdayName = weekday.map { "\($0)" } ?? "daily"
                let identifier = "\(reminder.id)-\(weekdayName)"
                let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
                try await notificationCenter.add(request)
                addedIdentifiers.append(identifier)
            }
        } catch {
            await notificationCenter.removePendingNotificationRequests(withIdentifiers: addedIdentifiers)
            throw error
        }

        let staleIdentifiers = Set(allNotificationIdentifiers(for: reminder.id))
            .subtracting(addedIdentifiers)
        if !staleIdentifiers.isEmpty {
            await notificationCenter.removePendingNotificationRequests(
                withIdentifiers: Array(staleIdentifiers)
            )
        }
    }

    private func ensureNotificationCapacity(for reminder: CityReminderGroup) async throws {
        let pending = await notificationCenter.pendingNotificationRequests()
        let otherCityNotificationCount = pending.filter { request in
            guard let reminderID = request.content.userInfo["reminderID"] as? String else {
                return false
            }
            return reminderID != reminder.id
        }.count
        let plannedCount = scheduledNotificationIdentifiers(
            for: reminder,
            after: now()
        ).count
        guard otherCityNotificationCount + plannedCount <= Self.maxCityNotificationRequests else {
            throw CityReminderError.notificationLimitReached
        }
    }

    private func cancelScheduledNotifications(for reminderID: String) async {
        await cancelPendingNotifications(for: reminderID)
        let identifiers = allNotificationIdentifiers(for: reminderID)
        await notificationCenter.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private func cancelPendingNotifications(for reminderID: String) async {
        let identifiers = allNotificationIdentifiers(for: reminderID)
        await notificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    private func allNotificationIdentifiers(for reminderID: String) -> [String] {
        ["\(reminderID)-daily"] + (1...7).map { "\(reminderID)-\($0)" }
    }

    private func scheduledNotificationIdentifiers(
        for reminder: CityReminderGroup,
        after date: Date
    ) -> [String] {
        guard !reminder.isPaused else { return [] }
        guard reminder.weekdayPolicy.requiresWeekdayFiltering else {
            return ["\(reminder.id)-daily"]
        }

        let workdays = resolvedWorkdays(for: reminder)
        return CityReminderScheduler.repeatWeekdays(
            after: date,
            timezoneId: reminder.timezoneId,
            hour: reminder.hour,
            minute: reminder.minute,
            targetTimezoneId: reminder.targetTimezoneId,
            localWorkdays: workdays.local,
            targetWorkdays: workdays.target,
            weekdayPolicy: reminder.weekdayPolicy
        ).map { "\(reminder.id)-\($0)" }
    }

    private func resolvedWorkdays(
        for reminder: CityReminderGroup
    ) -> (local: Workweek, target: Workweek) {
        let target = cityModel(withID: reminder.cityID)?.workdays
            ?? CityService.defaultWorkdays(
                cityName: reminder.cityName,
                timezoneId: reminder.targetTimezoneId
            )
        return (localWorkdaysProvider(), target)
    }

    private func nextOccurrence(
        for reminder: CityReminderGroup,
        after date: Date
    ) -> Date? {
        let workdays = resolvedWorkdays(for: reminder)
        return CityReminderScheduler.nextOccurrence(
            after: date,
            timezoneId: reminder.timezoneId,
            hour: reminder.hour,
            minute: reminder.minute,
            targetTimezoneId: reminder.targetTimezoneId,
            localWorkdays: workdays.local,
            targetWorkdays: workdays.target,
            weekdayPolicy: reminder.weekdayPolicy
        )
    }

    private func targetClockTime(
        for reminder: CityReminderGroup,
        at date: Date?
    ) -> (hour: Int, minute: Int) {
        guard let date,
              let timezone = TimeZone(identifier: reminder.targetTimezoneId) else {
            return (reminder.targetHour, reminder.targetMinute)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        return (hour, minute)
    }

    private func userInfo(
        for reminder: CityReminderGroup,
        sound: ReminderSound,
        targetHour: Int,
        targetMinute: Int
    ) -> [String: Any] {
        var info: [String: Any] = [
            "reminderID": reminder.id,
            "cityID": reminder.cityID.uuidString,
            "cityName": reminder.cityName,
            "timezoneId": reminder.timezoneId,
            "hour": reminder.hour,
            "minute": reminder.minute,
            "weekdayPolicy": reminder.weekdayPolicy.rawValue,
            "weekdaysOnly": reminder.weekdayPolicy.legacyWeekdaysOnly,
            "targetTimezoneId": reminder.targetTimezoneId,
            "targetHour": targetHour,
            "targetMinute": targetMinute,
            "scheduleVersion": Self.scheduleVersion,
            "localization": Self.localizationIdentifier,
            "reminderSoundID": sound.rawValue,
            "reminderSoundFingerprint": soundProvider.fingerprint(for: sound)
        ]
        if let triggerCityName = reminder.triggerCityName {
            info["triggerCityName"] = triggerCityName
        }
        if let triggerCityEn = reminder.triggerCityEn {
            info["triggerCityEn"] = triggerCityEn
        }
        return info
    }

    static func group(from request: UNNotificationRequest) -> CityReminderGroup? {
        let userInfo = request.content.userInfo
        guard let reminderID = userInfo["reminderID"] as? String,
              let storedCityID = userInfo["cityID"] as? String,
              let cityID = UUID(uuidString: storedCityID),
              let cityName = userInfo["cityName"] as? String,
              let timezoneId = userInfo["timezoneId"] as? String,
              let hour = userInfo["hour"] as? Int,
              let minute = userInfo["minute"] as? Int,
              let targetTimezoneId = userInfo["targetTimezoneId"] as? String,
              let targetHour = userInfo["targetHour"] as? Int,
              let targetMinute = userInfo["targetMinute"] as? Int else {
            return nil
        }
        let weekdayPolicy = (userInfo["weekdayPolicy"] as? String)
            .flatMap(CityReminderWeekdayPolicy.init(rawValue:))
            ?? CityReminderWeekdayPolicy(legacyWeekdaysOnly: userInfo["weekdaysOnly"] as? Bool ?? false)

        return CityReminderGroup(
            id: reminderID,
            cityID: cityID,
            cityName: cityName,
            timezoneId: timezoneId,
            hour: hour,
            minute: minute,
            weekdayPolicy: weekdayPolicy,
            targetTimezoneId: targetTimezoneId,
            targetHour: targetHour,
            targetMinute: targetMinute,
            triggerCityName: userInfo["triggerCityName"] as? String,
            triggerCityEn: userInfo["triggerCityEn"] as? String
        )
    }

    // MARK: - Persistence

    private func fetchModels<T>(_ fetch: FetchDescriptor<T>) throws -> [T] where T: PersistentModel {
        guard let modelContainer else {
            throw CityReminderError.persistenceFailed
        }
        let context = modelContainer.mainContext
        return try context.fetch(fetch)
    }

    private func reminderModel(withID id: String) throws -> ReminderModel? {
        guard let reminderID = UUID(uuidString: id) else {
            throw CityReminderError.persistenceFailed
        }
        let fetch = FetchDescriptor<ReminderModel>(predicate: #Predicate { $0.id == reminderID })
        return try fetchModels(fetch).first
    }

    private func cityModel(withID id: UUID) -> CityModel? {
        let fetch = FetchDescriptor<CityModel>(predicate: #Predicate { $0.id == id })
        return try? fetchModels(fetch).first
    }

    private func upsert(_ reminder: CityReminderGroup) throws {
        guard let reminderID = UUID(uuidString: reminder.id) else {
            throw CityReminderError.persistenceFailed
        }
        guard let modelContainer else {
            throw CityReminderError.persistenceFailed
        }
        let context = modelContainer.mainContext
        let existing = try reminderModel(withID: reminder.id)
        let model = existing ?? ReminderModel(
            id: reminderID,
            cityID: reminder.cityID,
            cityName: reminder.cityName,
            timezoneId: reminder.timezoneId,
            hour: reminder.hour,
            minute: reminder.minute,
            weekdayPolicy: reminder.weekdayPolicy,
            targetTimezoneId: reminder.targetTimezoneId,
            targetHour: reminder.targetHour,
            targetMinute: reminder.targetMinute,
            triggerCityName: reminder.triggerCityName,
            triggerCityEn: reminder.triggerCityEn
        )

        model.cityID = reminder.cityID
        model.cityName = reminder.cityName
        model.timezoneId = reminder.timezoneId
        model.hour = reminder.hour
        model.minute = reminder.minute
        model.weekdaysOnly = reminder.weekdayPolicy.legacyWeekdaysOnly
        model.weekdayPolicyRaw = reminder.weekdayPolicy.rawValue
        model.targetTimezoneId = reminder.targetTimezoneId
        model.targetHour = reminder.targetHour
        model.targetMinute = reminder.targetMinute
        model.isPaused = reminder.isPaused
        model.triggerCityName = reminder.triggerCityName
        model.triggerCityEn = reminder.triggerCityEn
        model.updatedAt = Date()
        if existing == nil {
            context.insert(model)
        }
        try context.save()
        CloudDataSyncInvalidation.post(
            .reminder,
            ids: [model.id]
        )
    }

    private func deleteModels(withIDs ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        guard let modelContainer else {
            throw CityReminderError.persistenceFailed
        }
        let context = modelContainer.mainContext
        let reminders = try context.fetch(FetchDescriptor<ReminderModel>())
        for reminder in reminders where ids.contains(reminder.id) {
            context.delete(reminder)
        }
        try context.save()
        CloudDataSyncInvalidation.post(
            .reminder,
            ids: Array(ids)
        )
    }

    private func cleanupOrphanedReminders() async throws {
        guard let modelContainer else {
            throw CityReminderError.persistenceFailed
        }
        let context = modelContainer.mainContext
        let cities = try context.fetch(FetchDescriptor<CityModel>())
        let validCityIDs = Set(cities.map(\.id))
        let reminders = try context.fetch(FetchDescriptor<ReminderModel>())

        let orphaned = reminders.filter { !validCityIDs.contains($0.cityID) }
        guard !orphaned.isEmpty else { return }

        for reminder in orphaned {
            context.delete(reminder)
        }
        try context.save()
        CloudDataSyncInvalidation.post(
            .reminder,
            ids: orphaned.map(\.id)
        )

        for reminder in orphaned {
            await cancelScheduledNotifications(for: reminder.id.uuidString)
        }
    }

    private func notificationBody(
        targetTimezoneId: String,
        targetDate: Date?,
        fallbackHour: Int,
        fallbackMinute: Int
    ) -> String {
        guard let targetDate,
              let timezone = TimeZone(identifier: targetTimezoneId) else {
            return String(format: "%02d:%02d", fallbackHour, fallbackMinute)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        formatter.timeZone = timezone

        return String(
            format: String(localized: "city.reminder.contactable.body"),
            formatter.string(from: targetDate)
        )
    }

    private func notificationTitle(for reminder: CityReminderGroup) -> String {
        let city = cityModel(withID: reminder.cityID)
        let matchedCity = CityService.matchCity(
            cityName: reminder.cityName,
            timezoneId: reminder.targetTimezoneId
        )
        return CityDisplay.primaryName(
            cityName: reminder.cityName,
            cityEn: city?.cityEn ?? matchedCity.en,
            customName: city?.customName
        )
    }
}
