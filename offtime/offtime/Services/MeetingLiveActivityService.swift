import ActivityKit
import Foundation

enum MeetingLiveActivityError: LocalizedError, Equatable {
    case activitiesDisabled
    case noUpcomingOccurrence
    case requestFailed

    var errorDescription: String? {
        switch self {
        case .activitiesDisabled:
            return String(localized: "meeting.liveActivity.error.disabled")
        case .noUpcomingOccurrence:
            return String(localized: "meeting.liveActivity.error.noUpcoming")
        case .requestFailed:
            return String(localized: "meeting.liveActivity.error.failed")
        }
    }

    var requiresSettingsAction: Bool {
        self == .activitiesDisabled
    }
}

@MainActor
final class MeetingLiveActivityService {
    static let shared = MeetingLiveActivityService()

    private struct Payload {
        let attributes: MeetingLiveActivityAttributes
        let state: MeetingLiveActivityAttributes.ContentState
    }

    private init() {}

    var areActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func isActive(for meetingID: UUID) -> Bool {
        activities(for: meetingID).isEmpty == false
    }

    static func supportsLiveActivity(for meeting: MeetingModel) -> Bool {
        meeting.scheduleSource == .inAppReminder
    }

    /// 越接近开始时刻（含进行中的会议），排序权重越高。
    static func relevanceScore(
        forStartDate startDate: Date,
        now: Date = Date()
    ) -> Double {
        let secondsUntilStart = max(startDate.timeIntervalSince(now), 0)
        return 1.0 / (1.0 + secondsUntilStart / 3_600.0)
    }

    func start(for meeting: MeetingModel, now: Date = Date()) async throws {
        guard areActivitiesEnabled else {
            throw MeetingLiveActivityError.activitiesDisabled
        }
        guard let payload = payload(for: meeting, now: now) else {
            throw MeetingLiveActivityError.noUpcomingOccurrence
        }

        let existingActivities = activities(for: meeting.id)
        if let existing = existingActivities.first,
           existing.attributes == payload.attributes {
            await existing.update(activityContent(for: payload.state, now: now))
            for duplicate in existingActivities.dropFirst() {
                await duplicate.end(nil, dismissalPolicy: .immediate)
            }
            await refreshRelevanceScores(now: now)
            return
        }

        for activity in existingActivities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }

        do {
            _ = try Activity.request(
                attributes: payload.attributes,
                content: activityContent(for: payload.state, now: now),
                pushType: nil
            )
        } catch {
            throw MeetingLiveActivityError.requestFailed
        }
        await refreshRelevanceScores(now: now)
    }

    func updateIfActive(for meeting: MeetingModel, now: Date = Date()) async {
        let existingActivities = activities(for: meeting.id)
        guard !existingActivities.isEmpty else { return }
        guard let payload = payload(for: meeting, now: now) else {
            await end(for: meeting.id)
            return
        }

        guard let existing = existingActivities.first,
              existing.attributes == payload.attributes else {
            await end(for: meeting.id)
            _ = try? await start(for: meeting, now: now)
            return
        }

        await existing.update(activityContent(for: payload.state, now: now))
        for duplicate in existingActivities.dropFirst() {
            await duplicate.end(nil, dismissalPolicy: .immediate)
        }
        await refreshRelevanceScores(now: now)
    }

    func reconcile(meetings: [MeetingModel], now: Date = Date()) async {
        let meetingsByID = Dictionary(
            uniqueKeysWithValues: meetings.map { ($0.id.uuidString, $0) }
        )
        for activity in Activity<MeetingLiveActivityAttributes>.activities {
            guard let meeting = meetingsByID[activity.attributes.meetingID],
                  let payload = payload(for: meeting, now: now) else {
                await activity.end(nil, dismissalPolicy: .immediate)
                continue
            }
            if activity.attributes == payload.attributes {
                await activity.update(activityContent(for: payload.state, now: now))
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
                _ = try? await start(for: meeting, now: now)
            }
        }
    }

    func end(for meetingID: UUID) async {
        for activity in activities(for: meetingID) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private func activities(for meetingID: UUID) -> [Activity<MeetingLiveActivityAttributes>] {
        Activity<MeetingLiveActivityAttributes>.activities.filter {
            $0.attributes.meetingID == meetingID.uuidString
        }
    }

    private func activityContent(
        for state: MeetingLiveActivityAttributes.ContentState,
        now: Date
    ) -> ActivityContent<MeetingLiveActivityAttributes.ContentState> {
        ActivityContent(
            state: state,
            staleDate: state.startDate,
            relevanceScore: Self.relevanceScore(
                forStartDate: state.startDate,
                now: now
            )
        )
    }

    /// 多条 Live Activity 并存时，按各自开始时间重新刷新权重，让最近一场排在前面。
    private func refreshRelevanceScores(now: Date) async {
        for activity in Activity<MeetingLiveActivityAttributes>.activities {
            await activity.update(
                activityContent(for: activity.content.state, now: now)
            )
        }
    }

    private func payload(
        for meeting: MeetingModel,
        now: Date
    ) -> Payload? {
        guard Self.supportsLiveActivity(for: meeting) else {
            return nil
        }
        guard let startDate = meeting.nextOccurrence(after: now) else {
            return nil
        }
        let endDate = startDate.addingTimeInterval(
            Double(max(meeting.durationMinutes, 1)) * 60
        )
        let trimmedTitle = meeting.title?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = trimmedTitle.isEmpty
            ? MeetingCalendarExportService.summary(for: meeting.calendarEvent)
            : trimmedTitle
        let use24Hour = UserDefaults.standard.object(
            forKey: "settings_use24Hour"
        ) as? Bool ?? Locale.systemUses24Hour

        let timezoneIds = meeting.participantTimezoneIds ?? []
        let participants: [MeetingLiveActivityParticipant] = meeting.participantNames.enumerated().map {
            index, cityName in
            let timezoneId = index < timezoneIds.count ? timezoneIds[index] : nil
            return MeetingLiveActivityParticipant(
                cityName: cityName,
                cityEn: index < meeting.participantEnNames.count
                    ? meeting.participantEnNames[index]
                    : cityName,
                timezoneId: timezoneId.flatMap {
                    TimeZone(identifier: $0) != nil ? $0 : nil
                },
                customName: meeting.participantCustomName(at: index),
                isLocal: meeting.isLocalParticipant(at: index)
            )
        }

        return Payload(
            attributes: MeetingLiveActivityAttributes(
                meetingID: meeting.id.uuidString,
                title: title,
                localTimezoneId: meeting.localTimezoneId,
                use24Hour: use24Hour,
                recurrenceTitle: meeting.recurrence?.frequency.localizedTitle,
                participants: participants
            ),
            state: MeetingLiveActivityAttributes.ContentState(
                startDate: startDate,
                endDate: endDate
            )
        )
    }
}
