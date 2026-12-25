import ActivityKit
import Foundation

nonisolated struct MeetingLiveActivityParticipant: Codable, Hashable, Sendable {
    let cityName: String
    let cityEn: String
    let timezoneId: String?
    let customName: String?
    let isLocal: Bool

    var hasValidTimezone: Bool {
        guard let timezoneId else { return false }
        return TimeZone(identifier: timezoneId) != nil
    }

    init(
        cityName: String,
        cityEn: String,
        timezoneId: String?,
        customName: String? = nil,
        isLocal: Bool = false
    ) {
        self.cityName = cityName
        self.cityEn = cityEn
        self.timezoneId = timezoneId
        self.customName = CityDisplay.normalizedCustomName(customName)
        self.isLocal = isLocal
    }

    private enum CodingKeys: String, CodingKey {
        case cityName
        case cityEn
        case timezoneId
        case customName
        case isLocal
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            cityName: try container.decode(String.self, forKey: .cityName),
            cityEn: try container.decode(String.self, forKey: .cityEn),
            timezoneId: try container.decodeIfPresent(String.self, forKey: .timezoneId),
            customName: try container.decodeIfPresent(String.self, forKey: .customName),
            isLocal: try container.decodeIfPresent(Bool.self, forKey: .isLocal) ?? false
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cityName, forKey: .cityName)
        try container.encode(cityEn, forKey: .cityEn)
        try container.encodeIfPresent(timezoneId, forKey: .timezoneId)
        try container.encodeIfPresent(customName, forKey: .customName)
        try container.encode(isLocal, forKey: .isLocal)
    }
}

extension Array where Element == MeetingLiveActivityParticipant {
    func nonLocalPrefix(_ maxLength: Int) -> [Element] {
        guard maxLength > 0 else { return [] }
        return Array(
            filter { !$0.isLocal && $0.hasValidTimezone }
                .prefix(maxLength)
        )
    }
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
