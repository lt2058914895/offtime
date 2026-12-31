import Foundation
import SwiftData
import UserNotifications

enum MeetingReminderServiceError: LocalizedError, Equatable {
    case authorizationDenied
    case reminderDatePassed
    case schedulingFailed
    case notificationLimitReached

    var errorDescription: String? {
        switch self {
        case .authorizationDenied:
            return String(
                format: String(localized: "meeting.reminder.error.authorization"),
                AppDisplay.name
            )
        case .reminderDatePassed:
            return String(localized: "meeting.reminder.error.timePassed")
        case .schedulingFailed:
            return String(localized: "meeting.reminder.error.schedule")
        case .notificationLimitReached:
            return String(localized: "meeting.reminder.error.limit")
        }
    }

    var requiresSettingsAction: Bool {
        self == .authorizationDenied
    }
}

enum MeetingReminderTiming {
    static func fireDate(
        startDate: Date,
        leadTimeMinutes: Int
    ) -> Date {
        startDate.addingTimeInterval(-Double(max(leadTimeMinutes, 0)) * 60)
    }

    static func isAvailable(
        startDate: Date,
        leadTimeMinutes: Int,
        now: Date = Date()
    ) -> Bool {
        fireDate(
            startDate: startDate,
            leadTimeMinutes: leadTimeMinutes
        ).timeIntervalSince(now) > 1
    }

    static func isAvailable(
        startDate: Date,
        durationMinutes: Int,
        recurrence: MeetingRecurrence?,
        leadTimeMinutes: Int,
        now: Date = Date()
    ) -> Bool {
        guard let recurrence else {
            return isAvailable(
                startDate: startDate,
                leadTimeMinutes: leadTimeMinutes,
                now: now
            )
        }

        return MeetingRecurrenceCalculator.occurrenceStarts(
            startDate: startDate,
            durationMinutes: durationMinutes,
            recurrence: recurrence,
            after: now,
            limit: 8
        ).contains { occurrenceStart in
            fireDate(
                startDate: occurrenceStart,
                leadTimeMinutes: leadTimeMinutes
            ).timeIntervalSince(now) > 1
        }
    }
}

@MainActor
final class MeetingReminderService {
    static let shared = MeetingReminderService()
    static let recurringNotificationCount = 8
    private static let maximumPendingNotificationCount = 64

    private let center: UserNotificationCenterProtocol
    private let soundProvider: ReminderSoundProviding
    private let resolvedSound: () -> ReminderSound

    private struct ReminderOccurrence {
        let startDate: Date
        let fireDate: Date
        let identifier: String
    }

    init(
        center: UserNotificationCenterProtocol? = nil,
        soundProvider: ReminderSoundProviding = BuiltInReminderSoundProvider(),
        resolvedSound: (() -> ReminderSound)? = nil
    ) {
        self.center = center ?? UserNotificationCenterAdapter()
        self.soundProvider = soundProvider
        self.resolvedSound = resolvedSound ?? {
            ReminderSoundPreferences.resolvedDefault(
                isProUnlocked: ProAccessService.shared.isUnlocked
            )
        }
    }

    func schedule(for meeting: MeetingModel) async throws -> String? {
        guard meeting.scheduleSource == .inAppReminder else {
            await cancel(for: meeting.id)
            return nil
        }
        guard let leadTimeMinutes = meeting.reminderLeadTimeMinutes else {
            await cancel(for: meeting.id)
            return nil
        }

        let now = Date()
        let occurrences = try reminderOccurrences(
            for: meeting,
            leadTimeMinutes: leadTimeMinutes,
            now: now
        )

        let status = await center.notificationAuthorizationStatus()
        let authorized: Bool
        switch status {
        case .authorized, .provisional, .ephemeral:
            authorized = true
        case .notDetermined:
            authorized = try await center.requestAuthorization(
                options: [.alert, .sound, .badge]
            )
        case .denied:
            authorized = false
        @unknown default:
            authorized = false
        }
        guard authorized else {
            throw MeetingReminderServiceError.authorizationDenied
        }

        let pending = await center.pendingNotificationRequests()
        let ownedPendingIdentifiers = Set(
            pending.map(\.identifier).filter {
                Self.isNotificationIdentifier($0, ownedBy: meeting.id)
            }
        )
        let occupiedSlots = pending.filter {
            !Self.isNotificationIdentifier($0.identifier, ownedBy: meeting.id)
        }.count
        let availableSlots = max(0, Self.maximumPendingNotificationCount - occupiedSlots)
        guard availableSlots > 0 else {
            throw MeetingReminderServiceError.notificationLimitReached
        }

        let selectedOccurrences = Array(occurrences.prefix(availableSlots))
        let selectedIdentifiers = Set(selectedOccurrences.map(\.identifier))
        var addedIdentifiers: [String] = []

        do {
            for occurrence in selectedOccurrences {
                let interval = occurrence.fireDate.timeIntervalSince(now)
                guard interval > 1 else { continue }
                let content = notificationContent(
                    for: meeting,
                    leadTimeMinutes: leadTimeMinutes,
                    occurrenceStartDate: occurrence.startDate
                )
                let request = UNNotificationRequest(
                    identifier: occurrence.identifier,
                    content: content,
                    trigger: UNTimeIntervalNotificationTrigger(
                        timeInterval: interval,
                        repeats: false
                    )
                )
                try await center.add(request)
                addedIdentifiers.append(occurrence.identifier)
            }
        } catch {
            let newlyAdded = addedIdentifiers.filter { !ownedPendingIdentifiers.contains($0) }
            if !newlyAdded.isEmpty {
                await center.removePendingNotificationRequests(withIdentifiers: newlyAdded)
            }
            throw MeetingReminderServiceError.schedulingFailed
        }

        guard let firstIdentifier = selectedOccurrences.first(where: {
            addedIdentifiers.contains($0.identifier)
        })?.identifier else {
            throw MeetingReminderServiceError.reminderDatePassed
        }

        let staleIdentifiers = Array(ownedPendingIdentifiers.subtracting(selectedIdentifiers))
        if !staleIdentifiers.isEmpty {
            await center.removePendingNotificationRequests(withIdentifiers: staleIdentifiers)
            await center.removeDeliveredNotifications(withIdentifiers: staleIdentifiers)
        }
        return firstIdentifier
    }

    func cancel(for meetingID: UUID) async {
        let pending = await center.pendingNotificationRequests()
        let pendingIdentifiers = pending
            .map(\.identifier)
            .filter { Self.isNotificationIdentifier($0, ownedBy: meetingID) }
        let identifiers = Set(
            pendingIdentifiers + [Self.notificationIdentifier(for: meetingID)]
        )
        await center.removePendingNotificationRequests(withIdentifiers: Array(identifiers))
        await center.removeDeliveredNotifications(withIdentifiers: Array(identifiers))
    }

    static func notificationIdentifier(for meetingID: UUID) -> String {
        "meeting-reminder-\(meetingID.uuidString)"
    }

    static func occurrenceNotificationIdentifier(
        for meetingID: UUID,
        occurrenceStartDate: Date
    ) -> String {
        let timestamp = Int(occurrenceStartDate.timeIntervalSince1970)
        return "\(notificationIdentifier(for: meetingID))-\(timestamp)"
    }

    static func isNotificationIdentifier(
        _ identifier: String,
        ownedBy meetingID: UUID
    ) -> Bool {
        let prefix = notificationIdentifier(for: meetingID)
        return identifier == prefix || identifier.hasPrefix("\(prefix)-")
    }

    func notificationAuthorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationAuthorizationStatus()
    }

    /// 全局提醒音效变化后，重建所有仍有效的应用内日程通知。
    @discardableResult
    func rescheduleAll(in modelContainer: ModelContainer) async -> ReminderSchedulingReport {
        var report = ReminderSchedulingReport()
        let context = modelContainer.mainContext
        guard let meetings = try? context.fetch(FetchDescriptor<MeetingModel>()) else {
            return report
        }

        var didChange = false
        await cancelOrphanedMeetingNotifications(
            existingMeetingIDs: Set(meetings.map(\.id))
        )
        for meeting in meetings {
            if meeting.scheduleSource == .systemCalendar {
                await cancel(for: meeting.id)
            }
            if meeting.notificationIdentifier != nil {
                meeting.notificationIdentifier = nil
                didChange = true
            }
        }
        if didChange {
            try? context.save()
        }

        switch await center.notificationAuthorizationStatus() {
        case .authorized, .provisional, .ephemeral:
            break
        case .notDetermined, .denied:
            report.skippedForAuthorization = true
            return report
        @unknown default:
            report.skippedForAuthorization = true
            return report
        }

        let now = Date()
        for meeting in meetings
        where meeting.scheduleSource == .inAppReminder
            && meeting.reminderLeadTimeMinutes != nil {
            let leadTimeMinutes = meeting.reminderLeadTimeMinutes ?? 0
            guard hasSchedulableReminder(
                for: meeting,
                leadTimeMinutes: leadTimeMinutes,
                now: now
            ) else {
                await cancel(for: meeting.id)
                continue
            }

            do {
                _ = try await schedule(for: meeting)
                report.scheduledCount += 1
            } catch let error as MeetingReminderServiceError {
                if error != .reminderDatePassed {
                    report.failures.append(error.localizedDescription)
                }
            } catch {
                report.failures.append(error.localizedDescription)
            }
        }

        return report
    }

    private func cancelOrphanedMeetingNotifications(
        existingMeetingIDs: Set<UUID>
    ) async {
        let prefix = "meeting-reminder-"
        let pending = await center.pendingNotificationRequests()
        let orphanedIDs = pending.map(\.identifier).filter { identifier in
            guard identifier.hasPrefix(prefix) else { return false }
            let remainder = identifier.dropFirst(prefix.count)
            let uuidString = String(remainder.prefix(36))
            guard let meetingID = UUID(uuidString: uuidString) else {
                return false
            }
            return !existingMeetingIDs.contains(meetingID)
        }
        guard !orphanedIDs.isEmpty else { return }
        await center.removePendingNotificationRequests(
            withIdentifiers: orphanedIDs
        )
        await center.removeDeliveredNotifications(
            withIdentifiers: orphanedIDs
        )
    }

    private func reminderOccurrences(
        for meeting: MeetingModel,
        leadTimeMinutes: Int,
        now: Date
    ) throws -> [ReminderOccurrence] {
        guard MeetingRecurrenceCalculator.nextOccurrence(
            startDate: meeting.startDate,
            durationMinutes: meeting.durationMinutes,
            recurrence: meeting.recurrence,
            after: now
        ) != nil else {
            throw MeetingReminderServiceError.reminderDatePassed
        }

        let candidateStarts: [Date]
        if meeting.recurrence == nil {
            candidateStarts = [meeting.startDate]
        } else {
            candidateStarts = MeetingRecurrenceCalculator.occurrenceStarts(
                startDate: meeting.startDate,
                durationMinutes: meeting.durationMinutes,
                recurrence: meeting.recurrence,
                after: now,
                limit: Self.recurringNotificationCount * 2
            )
        }

        let occurrences = candidateStarts.compactMap { startDate -> ReminderOccurrence? in
            let fireDate = MeetingReminderTiming.fireDate(
                startDate: startDate,
                leadTimeMinutes: leadTimeMinutes
            )
            guard fireDate.timeIntervalSince(now) > 1 else { return nil }
            let identifier = meeting.recurrence == nil
                ? Self.notificationIdentifier(for: meeting.id)
                : Self.occurrenceNotificationIdentifier(
                    for: meeting.id,
                    occurrenceStartDate: startDate
                )
            return ReminderOccurrence(
                startDate: startDate,
                fireDate: fireDate,
                identifier: identifier
            )
        }

        guard !occurrences.isEmpty else {
            throw MeetingReminderServiceError.reminderDatePassed
        }
        if meeting.recurrence == nil {
            return occurrences
        }
        return Array(occurrences.prefix(Self.recurringNotificationCount))
    }

    private func hasSchedulableReminder(
        for meeting: MeetingModel,
        leadTimeMinutes: Int,
        now: Date
    ) -> Bool {
        guard let occurrences = try? reminderOccurrences(
            for: meeting,
            leadTimeMinutes: leadTimeMinutes,
            now: now
        ) else {
            return false
        }
        return !occurrences.isEmpty
    }

    private func notificationContent(
        for meeting: MeetingModel,
        leadTimeMinutes: Int,
        occurrenceStartDate: Date
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        let trimmedTitle = meeting.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        content.title = trimmedTitle.isEmpty
            ? String(localized: "meeting.ics.summary.empty")
            : trimmedTitle
        content.body = reminderBody(
            for: meeting,
            leadTimeMinutes: leadTimeMinutes
        )
        let sound = resolvedSound()
        content.sound = soundProvider.notificationSound(for: sound)
        content.userInfo = [
            "meetingID": meeting.id.uuidString,
            "notificationType": "meetingReminder",
            "reminderSoundID": sound.rawValue,
            "occurrenceStart": occurrenceStartDate.timeIntervalSince1970
        ]
        return content
    }

    private func reminderBody(
        for meeting: MeetingModel,
        leadTimeMinutes: Int
    ) -> String {
        let status = reminderStatusText(for: leadTimeMinutes)
        let notes = meeting.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return notes.isEmpty ? status : "\(status)\n\(notes)"
    }

    private func reminderStatusText(for minutes: Int) -> String {
        if minutes == 0 {
            return String(localized: "meeting.reminder.body.started")
        }
        if minutes % 10_080 == 0 {
            return LocalizedCountText.message(
                singularKey: "meeting.reminder.body.weeksRemaining.one",
                pluralKey: "meeting.reminder.body.weeksRemaining.many",
                count: minutes / 10_080
            )
        }
        if minutes % 1_440 == 0 {
            return LocalizedCountText.message(
                singularKey: "meeting.reminder.body.daysRemaining.one",
                pluralKey: "meeting.reminder.body.daysRemaining.many",
                count: minutes / 1_440
            )
        }
        if minutes % 60 == 0 {
            return LocalizedCountText.message(
                singularKey: "meeting.reminder.body.hoursRemaining.one",
                pluralKey: "meeting.reminder.body.hoursRemaining.many",
                count: minutes / 60
            )
        }
        return LocalizedCountText.message(
            singularKey: "meeting.reminder.body.minutesRemaining.one",
            pluralKey: "meeting.reminder.body.minutesRemaining.many",
            count: minutes
        )
    }
}
