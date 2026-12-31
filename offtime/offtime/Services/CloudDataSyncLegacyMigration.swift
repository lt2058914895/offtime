import Foundation
import SwiftData

enum CloudDataSyncLegacyMigration {
    static let baselineDate = Date(timeIntervalSince1970: 1)

    @discardableResult
    static func normalizeLegacyTimestamps(
        in context: ModelContext
    ) throws -> Bool {
        var didChange = false

        for city in try context.fetch(FetchDescriptor<CityModel>())
        where city.updatedAt != baselineDate {
            city.updatedAt = baselineDate
            didChange = true
        }
        for meeting in try context.fetch(FetchDescriptor<MeetingModel>())
        where meeting.updatedAt != baselineDate {
            meeting.updatedAt = baselineDate
            didChange = true
        }
        for reminder in try context.fetch(FetchDescriptor<ReminderModel>())
        where reminder.updatedAt != baselineDate {
            reminder.updatedAt = baselineDate
            didChange = true
        }
        for group in try context.fetch(
            FetchDescriptor<MeetingParticipantGroupModel>()
        ) where group.updatedAt != baselineDate {
            group.updatedAt = baselineDate
            didChange = true
        }
        return didChange
    }
}
