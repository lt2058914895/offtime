import Foundation

nonisolated enum MeetingParticipantGroupRules {
    static let minimumMemberCount = 2
    static let freeGroupLimit = 1
    static let maxNameLength = 20
    static let localMemberID = "local"

    static func normalizedName(_ rawName: String) -> String? {
        guard rawName.rangeOfCharacter(from: .newlines) == nil else {
            return nil
        }
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxNameLength else {
            return nil
        }
        return trimmed
    }

    static func normalizedMemberIDs(_ memberIDs: [String]) -> [String] {
        var seen = Set<String>()
        var normalized: [String] = []
        normalized.reserveCapacity(memberIDs.count)
        for memberID in memberIDs {
            let canonicalID = canonicalMemberID(memberID)
            guard seen.insert(canonicalID).inserted else { continue }
            normalized.append(canonicalID)
        }
        return normalized
    }

    static func canonicalMemberID(_ memberID: String) -> String {
        guard memberID != localMemberID,
              let uuid = UUID(uuidString: memberID) else {
            return memberID
        }
        return uuid.uuidString
    }

    static func namesAreEqual(_ lhs: String, _ rhs: String) -> Bool {
        lhs.localizedCaseInsensitiveCompare(rhs) == .orderedSame
    }
}

nonisolated struct MeetingParticipantGroupSnapshot:
    Identifiable,
    Hashable,
    Sendable {
    let id: UUID
    let name: String
    let memberIDs: [String]
    let sortIndex: Int
    let createdAt: Date
    let updatedAt: Date

    init(group: MeetingParticipantGroupModel) {
        id = group.id
        name = group.name
        memberIDs = group.memberIDs
        sortIndex = group.sortIndex
        createdAt = group.createdAt
        updatedAt = group.updatedAt
    }
}

nonisolated struct MeetingParticipantGroupBatch: Equatable, Sendable {
    let groups: [MeetingParticipantGroupSnapshot]
    let revision: UInt64
}
