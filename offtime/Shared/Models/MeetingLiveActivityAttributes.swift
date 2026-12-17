import ActivityKit
import Foundation

nonisolated struct MeetingLiveActivityParticipant: Codable, Hashable, Sendable {
    let cityName: String
    let cityEn: String
    let timezoneId: String?
}

nonisolated struct MeetingLiveActivityAttributes: ActivityAttributes, Hashable {
    nonisolated struct ContentState: Codable, Hashable, Sendable {
        let startDate: Date
        let endDate: Date
    }

    let meetingID: String
    let title: String
    let localTimezoneId: String
    let use24Hour: Bool
    let recurrenceTitle: String?
    let participants: [MeetingLiveActivityParticipant]
}
