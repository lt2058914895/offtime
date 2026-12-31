import CryptoKit
import Foundation

nonisolated enum CloudDataSyncEntityType: String, Codable, Sendable {
    case city
    case meeting
    case reminder
    case participantGroup
}

nonisolated struct CloudDataSyncCityPayload: Codable, Equatable, Sendable {
    var id: UUID
    var cityName: String
    var cityEn: String
    var customName: String?
    var timezoneId: String
    var country: String
    var sortIndex: Int
    var workStartHour: Int
    var workEndHour: Int
    var localWorkStart: Int
    var localWorkEnd: Int
    var workStartMinutes: Int?
    var workEndMinutes: Int?
    var localWorkStartMinutes: Int?
    var localWorkEndMinutes: Int?
    var workdayMaskRaw: Int?
    var updatedAt: Date
}

nonisolated struct CloudDataSyncMeetingPayload: Codable, Equatable, Sendable {
    var id: UUID
    var startDate: Date
    var durationMinutes: Int
    var localTimezoneId: String
    var participantNames: [String]
    var participantEnNames: [String]
    var participantTimezoneIds: [String]?
    var participantCustomNames: [String]?
    var participantLocalFlags: [Bool]?
    var createdAt: Date
    var title: String?
    var notes: String?
    var reminderLeadTimeMinutes: Int?
    var scheduleSourceRaw: String?
    var recurrenceFrequencyRaw: String?
    var recurrenceAnchorTimezoneId: String?
    var recurrenceEndDate: Date?
    var updatedAt: Date
}

nonisolated struct CloudDataSyncReminderPayload: Codable, Equatable, Sendable {
    var id: UUID
    var cityID: UUID
    var cityName: String
    var timezoneId: String
    var hour: Int
    var minute: Int
    var weekdaysOnly: Bool
    var weekdayPolicyRaw: String?
    var targetTimezoneId: String
    var targetHour: Int
    var targetMinute: Int
    var isPaused: Bool
    var triggerCityName: String?
    var triggerCityEn: String?
    var createdAt: Date
    var updatedAt: Date
}

nonisolated struct CloudDataSyncGroupPayload: Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var memberIDs: [String]
    var sortIndex: Int
    var createdAt: Date
    var updatedAt: Date
}

nonisolated struct CloudDataSyncVersion: Equatable, Sendable {
    let entityType: CloudDataSyncEntityType
    let entityID: UUID
    let updatedAt: Date
    let fingerprint: String
    let isDeleted: Bool
    var logicalVersion: Int64 = 0
}

nonisolated enum CloudDataSyncMergeDecision: Equatable, Sendable {
    case useRemote
    case useLocal
    case identical

    static func resolve(
        local: CloudDataSyncVersion,
        remote: CloudDataSyncVersion
    ) -> CloudDataSyncMergeDecision {
        if remote.logicalVersion != local.logicalVersion {
            return remote.logicalVersion > local.logicalVersion
                ? .useRemote
                : .useLocal
        }
        let localTimestamp = millisecondTimestamp(local.updatedAt)
        let remoteTimestamp = millisecondTimestamp(remote.updatedAt)
        if remoteTimestamp > localTimestamp {
            return .useRemote
        }
        if localTimestamp > remoteTimestamp {
            return .useLocal
        }
        if local.fingerprint == remote.fingerprint {
            return .identical
        }
        // Deterministic tie-break ensures devices converge when clocks match.
        return remote.fingerprint > local.fingerprint ? .useRemote : .useLocal
    }

    private static func millisecondTimestamp(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000).rounded())
    }
}

nonisolated enum CloudDataSyncCodec {
    static let payloadVersion: Int64 = 1

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try decoder.decode(type, from: data)
    }

    static func recordName(
        entityType: CloudDataSyncEntityType,
        entityID: UUID
    ) -> String {
        "\(entityType.rawValue).\(entityID.uuidString.lowercased())"
    }

    static func fingerprint(
        entityType: CloudDataSyncEntityType,
        entityID: UUID,
        updatedAt: Date,
        isDeleted: Bool,
        payload: Data?
    ) -> String {
        var data = Data()
        data.append(Data("v\(payloadVersion)|".utf8))
        data.append(Data(entityType.rawValue.utf8))
        data.append(0)
        data.append(Data(entityID.uuidString.lowercased().utf8))
        data.append(0)
        data.append(Data(timestampText(updatedAt).utf8))
        data.append(0)
        data.append(Data((isDeleted ? "1" : "0").utf8))
        data.append(0)
        if let payload {
            data.append(payload)
        } else {
            data.append(Data("null".utf8))
        }
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func timestampText(_ date: Date) -> String {
        String(Int64((date.timeIntervalSince1970 * 1_000).rounded()))
    }
}
