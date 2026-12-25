import Combine
import Foundation

enum MeetingAvoidanceEnableResult: Equatable {
    case enabled
    case proRequired
    case calendarAccessDenied
}

enum MeetingAvoidanceAccessRevalidation: Equatable {
    case notEnabled
    case accessAvailable
    case accessRevoked
}

@MainActor
final class MeetingAvoidanceService: ObservableObject {
    static let shared = MeetingAvoidanceService()
    static let preferenceKey = "meeting_avoidExistingSchedules"

    @Published private(set) var isPreferenceEnabled: Bool

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isPreferenceEnabled = defaults.bool(forKey: Self.preferenceKey)
    }

    func isEffectivelyEnabled(isProUnlocked: Bool) -> Bool {
        isProUnlocked && isPreferenceEnabled
    }

    func disable() {
        if updatePreference(false) {
            invalidateBusyIntervalCache()
        }
    }

    func revalidateCalendarAccess(isProUnlocked: Bool) -> MeetingAvoidanceAccessRevalidation {
        guard isEffectivelyEnabled(isProUnlocked: isProUnlocked) else {
            return .notEnabled
        }
        guard MeetingCalendarService.shared.accessStatus.canReadEvents else {
            if updatePreference(false) {
                invalidateBusyIntervalCache()
            }
            return .accessRevoked
        }
        return .accessAvailable
    }

    func enable(isProUnlocked: Bool) async -> MeetingAvoidanceEnableResult {
        guard isProUnlocked else {
            return .proRequired
        }

        let calendarService = MeetingCalendarService.shared
        switch calendarService.accessStatus {
        case .fullAccess:
            await calendarService.invalidateBusyIntervalCache()
            updatePreference(true)
            return .enabled
        case .notDetermined, .writeOnly:
            let granted = await calendarService.requestFullCalendarAccessIfNeeded()
            guard granted, calendarService.accessStatus.canReadEvents else {
                if updatePreference(false) {
                    invalidateBusyIntervalCache()
                }
                return .calendarAccessDenied
            }
            await calendarService.invalidateBusyIntervalCache()
            updatePreference(true)
            return .enabled
        case .denied, .restricted:
            if updatePreference(false) {
                invalidateBusyIntervalCache()
            }
            return .calendarAccessDenied
        }
    }

    @discardableResult
    private func updatePreference(_ enabled: Bool) -> Bool {
        let didChange = isPreferenceEnabled != enabled
        if didChange {
            isPreferenceEnabled = enabled
        }
        defaults.set(enabled, forKey: Self.preferenceKey)
        return didChange
    }

    private func invalidateBusyIntervalCache() {
        Task { @MainActor in
            await MeetingCalendarService.shared.invalidateBusyIntervalCache()
        }
    }
}
