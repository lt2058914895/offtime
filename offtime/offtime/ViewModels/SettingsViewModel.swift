import Foundation
import Combine
import SwiftData

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var use24Hour: Bool = AppSettings.defaults.use24Hour
    @Published var themeMode: ThemeMode = AppSettings.defaults.themeMode
    @Published var reminderCount = 0
    @Published var errorMessage: String?
    
    private let cityService = CityService.shared
    private let reminderService: CityReminderService
    private let proAccessService: ProAccessService
    private var reminderCountTask: Task<Void, Never>?
    
    init(
        reminderService: CityReminderService? = nil,
        proAccessService: ProAccessService? = nil
    ) {
        self.reminderService = reminderService ?? CityReminderService(
            modelContainer: CityService.shared.modelContainer
        )
        self.proAccessService = proAccessService ?? .shared
        loadSettings()
    }
    
    private func loadSettings() {
        use24Hour = UserDefaults.standard.object(forKey: "settings_use24Hour") as? Bool
            ?? Locale.systemUses24Hour
        let themeRaw = UserDefaults.standard.integer(forKey: "settings_themeMode")
        themeMode = ThemeMode(rawValue: themeRaw) ?? .system
    }

    func reloadSettings() {
        loadSettings()
    }
    
    private func saveSettings() {
        UserDefaults.standard.set(use24Hour, forKey: "settings_use24Hour")
        UserDefaults.standard.set(themeMode.rawValue, forKey: "settings_themeMode")
    }
    
    @discardableResult
    func applyDefaultReminderSound(_ sound: ReminderSound) async -> ReminderSound {
        let appliedSound = ReminderSoundPreferences.saveDefault(
            sound,
            isProUnlocked: proAccessService.isUnlocked
        )
        var skippedForAuthorization = false
        var failureCount = 0

        let cityReport = await reminderService.rescheduleRemindersForSoundChange()
        skippedForAuthorization = cityReport.skippedForAuthorization
        failureCount += cityReport.failures.count

        if let modelContainer = cityService.modelContainer {
            let meetingReport = await MeetingReminderService.shared.rescheduleAll(
                in: modelContainer
            )
            skippedForAuthorization =
                skippedForAuthorization || meetingReport.skippedForAuthorization
            failureCount += meetingReport.failures.count
        }

        if skippedForAuthorization {
            errorMessage = String(localized: "reminder.sound.reschedule.notificationsOff")
        } else if failureCount > 0 {
            errorMessage = LocalizedCountText.message(
                singularKey: "reminder.sound.reschedule.failed.one",
                pluralKey: "reminder.sound.reschedule.failed.many",
                count: failureCount
            )
        }
        return appliedSound
    }

    func refreshReminderCount() {
        reminderCountTask?.cancel()
        guard let modelContainer = cityService.modelContainer else {
            reminderCount = 0
            return
        }
        reminderCountTask = Task { [weak self] in
            let count = await Self.fetchReminderCount(in: modelContainer)
            guard !Task.isCancelled else { return }
            self?.reminderCount = count
        }
    }

    nonisolated private static func fetchReminderCount(in modelContainer: ModelContainer) async -> Int {
        await Task.detached(priority: .utility) {
            let context = ModelContext(modelContainer)
            return (try? context.fetchCount(FetchDescriptor<ReminderModel>())) ?? 0
        }.value
    }
    
    func updateTheme(_ mode: ThemeMode) {
        themeMode = mode
        saveSettings()
    }
    
    func dismissError() {
        errorMessage = nil
    }
}
