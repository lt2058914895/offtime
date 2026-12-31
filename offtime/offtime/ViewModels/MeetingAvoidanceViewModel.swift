import Combine
import Foundation

@MainActor
final class MeetingAvoidanceViewModel: ObservableObject {
    @Published var showProPaywall = false
    @Published var calendarAccessAlert: MeetingScheduleAlert?
    @Published private(set) var isRequestingCalendarAccess = false

    private let service: MeetingAvoidanceService
    private var shouldEnableAfterUnlock = false

    init(service: MeetingAvoidanceService? = nil) {
        self.service = service ?? .shared
    }

    func isEnabled(isProUnlocked: Bool) -> Bool {
        service.isEffectivelyEnabled(isProUnlocked: isProUnlocked)
    }

    func setEnabled(_ enabled: Bool, isProUnlocked: Bool) {
        guard enabled != isEnabled(isProUnlocked: isProUnlocked) else {
            return
        }
        guard enabled else {
            service.disable()
            return
        }
        guard isProUnlocked else {
            presentProPaywall(enableAfterUnlock: true)
            return
        }
        requestEnable(isProUnlocked: isProUnlocked)
    }

    func presentProPaywall(enableAfterUnlock: Bool) {
        shouldEnableAfterUnlock = enableAfterUnlock
        showProPaywall = true
    }

    func handleProPaywallDismissed(isProUnlocked: Bool) {
        let shouldEnable = shouldEnableAfterUnlock
        shouldEnableAfterUnlock = false
        guard shouldEnable, isProUnlocked else {
            return
        }
        requestEnable(isProUnlocked: isProUnlocked)
    }

    private func requestEnable(isProUnlocked: Bool) {
        guard !isRequestingCalendarAccess else {
            return
        }
        Task { @MainActor in
            await enableAvoidance(isProUnlocked: isProUnlocked)
        }
    }

    private func enableAvoidance(isProUnlocked: Bool) async {
        guard !isRequestingCalendarAccess else {
            return
        }
        isRequestingCalendarAccess = true
        defer { isRequestingCalendarAccess = false }

        switch await service.enable(isProUnlocked: isProUnlocked) {
        case .enabled:
            break
        case .proRequired:
            presentProPaywall(enableAfterUnlock: true)
        case .calendarAccessDenied:
            handleCalendarAccessDenied()
        }
    }

    func handleCalendarAccessDenied() {
        service.disable()
        showCalendarAccessDeniedAlert()
    }

    @discardableResult
    func revalidateCalendarAccess(isProUnlocked: Bool) -> Bool {
        guard service.revalidateCalendarAccess(isProUnlocked: isProUnlocked) == .accessRevoked else {
            return true
        }
        showCalendarAccessDeniedAlert()
        return false
    }

    private func showCalendarAccessDeniedAlert() {
        calendarAccessAlert = .calendarFullAccessRequired
    }
}
