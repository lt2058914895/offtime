import Foundation

nonisolated struct MeetingCountdownParts: Equatable, Sendable {
    let days: Int
    let hours: Int
    let minutes: Int
}

nonisolated enum MeetingLiveActivityCountdown {
    static let preciseThreshold: TimeInterval = 24 * 60 * 60

    static func shouldShowDays(
        until startDate: Date,
        now: Date = Date()
    ) -> Bool {
        startDate.timeIntervalSince(now) >= preciseThreshold
    }

    static func components(
        until startDate: Date,
        now: Date = Date()
    ) -> MeetingCountdownParts {
        components(
            forRemainingSeconds: startDate.timeIntervalSince(now)
        )
    }

    static func components(
        forRemainingSeconds remainingSeconds: TimeInterval
    ) -> MeetingCountdownParts {
        let totalSeconds = max(0, Int(remainingSeconds.rounded(.down)))
        let days = totalSeconds / 86_400
        let hours = (totalSeconds % 86_400) / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        return MeetingCountdownParts(
            days: days,
            hours: hours,
            minutes: minutes
        )
    }
}
