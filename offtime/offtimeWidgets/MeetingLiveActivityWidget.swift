import ActivityKit
import SwiftUI
import WidgetKit

struct MeetingLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MeetingLiveActivityAttributes.self) { context in
            MeetingLiveActivityLockScreenView(context: context)
                .activityBackgroundTint(Color.blue.opacity(0.10))
                .activitySystemActionForegroundColor(.blue)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar.badge.clock")
                            .foregroundStyle(.blue)
                        Text(context.attributes.title)
                            .font(.headline)
                            .lineLimit(1)
                    }
                }

                DynamicIslandExpandedRegion(.trailing) {
                    if let presentation = MeetingLiveActivityTime.countdownPresentation(
                        for: context
                    ) {
                        switch presentation {
                        case .days(let parts):
                            Text(MeetingLiveActivityCountdownText.full(parts))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: 92, alignment: .trailing)
                        case .timer(let range):
                            Text(timerInterval: range, countsDown: true)
                                .font(.headline.monospacedDigit())
                                .lineLimit(1)
                                .frame(maxWidth: 62, alignment: .trailing)
                        }
                    }
                }

                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(MeetingLiveActivityTime.localDateText(for: context))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(MeetingLiveActivityTime.localTimeText(for: context))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .lineLimit(1)
                        }

                        Spacer(minLength: 6)

                        ForEach(
                            Array(
                                context.attributes.participants.nonLocalPrefix(2).enumerated()
                            ),
                            id: \.offset
                        ) { _, participant in
                            if let text = MeetingLiveActivityTime.participantTimeText(
                                participant,
                                context: context
                            ) {
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(
                                        CityDisplay.combinedName(
                                            cityName: participant.cityName,
                                            cityEn: participant.cityEn,
                                            customName: participant.customName
                                        )
                                    )
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)

                                    Text(text)
                                        .font(.caption2.weight(.medium).monospacedDigit())
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: "calendar.badge.clock")
                    .foregroundStyle(.blue)
            } compactTrailing: {
                if let presentation = MeetingLiveActivityTime.countdownPresentation(
                    for: context
                ) {
                    switch presentation {
                    case .days(let parts):
                        Text(MeetingLiveActivityCountdownText.daysCompact(parts))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                            .frame(width: 44, alignment: .trailing)
                    case .timer(let range):
                        Text(timerInterval: range, countsDown: true)
                            .font(.caption.monospacedDigit())
                            .multilineTextAlignment(.trailing)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            } minimal: {
                Image(systemName: "calendar.badge.clock")
                    .foregroundStyle(.blue)
            }
            .keylineTint(.blue)
        }
    }
}

private struct MeetingLiveActivityLockScreenView: View {
    let context: ActivityViewContext<MeetingLiveActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "calendar.badge.clock")
                    .foregroundStyle(.blue)

                Text(context.attributes.title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 6)

                if let recurrenceTitle = context.attributes.recurrenceTitle,
                   !recurrenceTitle.isEmpty {
                    Text(recurrenceTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.blue.opacity(0.14), in: Capsule())
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(MeetingLiveActivityTime.localDateText(for: context))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(MeetingLiveActivityTime.localTimeText(for: context))
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 8)

                if let presentation = MeetingLiveActivityTime.countdownPresentation(
                    for: context
                ) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(MeetingLiveActivityTime.countdownCaption(for: context))
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        switch presentation {
                        case .days(let parts):
                            Text(MeetingLiveActivityCountdownText.full(parts))
                                .font(.title3.weight(.bold).monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: 160, alignment: .trailing)
                        case .timer(let range):
                            Text(timerInterval: range, countsDown: true)
                                .font(.title2.weight(.bold).monospacedDigit())
                                .lineLimit(1)
                                .frame(maxWidth: 112, alignment: .trailing)
                        }
                    }
                }
            }

            let participants = context.attributes.participants.nonLocalPrefix(3)
            if !participants.isEmpty {
                Divider()

                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(participants.enumerated()), id: \.offset) { _, participant in
                        if let timeText = MeetingLiveActivityTime.participantTimeText(
                            participant,
                            context: context
                        ) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(
                                    CityDisplay.primaryName(
                                        cityName: participant.cityName,
                                        cityEn: participant.cityEn,
                                        customName: participant.customName
                                    )
                                )
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)

                                if let secondary = CityDisplay.secondaryName(
                                    cityName: participant.cityName,
                                    cityEn: participant.cityEn,
                                    customName: participant.customName
                                ) {
                                    Text(secondary)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }

                                Text(timeText)
                                    .font(.caption.weight(.medium).monospacedDigit())
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

private enum MeetingLiveActivityCountdownPresentation {
    case days(MeetingCountdownParts)
    case timer(ClosedRange<Date>)
}

private enum MeetingLiveActivityCountdownText {
    static func daysCompact(_ parts: MeetingCountdownParts) -> String {
        String(
            format: String(localized: "meeting.liveActivity.countdown.days"),
            parts.days
        )
    }

    static func full(_ parts: MeetingCountdownParts) -> String {
        var components = [daysCompact(parts)]
        if parts.hours > 0 {
            components.append(
                String(
                    format: String(localized: "meeting.liveActivity.countdown.hours"),
                    parts.hours
                )
            )
        }
        if parts.minutes > 0 {
            components.append(
                String(
                    format: String(localized: "meeting.liveActivity.countdown.minutes"),
                    parts.minutes
                )
            )
        }
        return components.joined(
            separator: String(localized: "meeting.liveActivity.countdown.separator")
        )
    }
}

private enum MeetingLiveActivityTime {
    static func countdownPresentation(
        for context: ActivityViewContext<MeetingLiveActivityAttributes>,
        now: Date = Date()
    ) -> MeetingLiveActivityCountdownPresentation? {
        if MeetingLiveActivityCountdown.shouldShowDays(
            until: context.state.startDate,
            now: now
        ) {
            return .days(
                MeetingLiveActivityCountdown.components(
                    until: context.state.startDate,
                    now: now
                )
            )
        }
        guard now < context.state.endDate else { return nil }
        let target = now < context.state.startDate
            ? context.state.startDate
            : context.state.endDate
        guard target > now else { return nil }
        return .timer(now...target)
    }

    static func countdownCaption(
        for context: ActivityViewContext<MeetingLiveActivityAttributes>
    ) -> String {
        let now = Date()
        if now < context.state.startDate {
            return String(localized: "meeting.liveActivity.countdown")
        }
        return String(localized: "meeting.liveActivity.remaining")
    }

    static func localTimezone(
        for context: ActivityViewContext<MeetingLiveActivityAttributes>
    ) -> TimeZone {
        TimeZone(identifier: context.attributes.localTimezoneId) ?? .current
    }

    static func localDateText(
        for context: ActivityViewContext<MeetingLiveActivityAttributes>
    ) -> String {
        DateDisplayFormat.dateWithWeekday(
            context.state.startDate,
            timezone: localTimezone(for: context)
        )
    }

    static func localTimeText(
        for context: ActivityViewContext<MeetingLiveActivityAttributes>
    ) -> String {
        DateDisplayFormat.timeRange(
            start: context.state.startDate,
            end: context.state.endDate,
            timezone: localTimezone(for: context),
            use24Hour: context.attributes.use24Hour
        )
    }

    static func participantTimeText(
        _ participant: MeetingLiveActivityParticipant,
        context: ActivityViewContext<MeetingLiveActivityAttributes>
    ) -> String? {
        guard let timezoneId = participant.timezoneId,
              let timeZone = TimeZone(identifier: timezoneId) else {
            return nil
        }
        return DateDisplayFormat.timeRange(
            start: context.state.startDate,
            end: context.state.endDate,
            timezone: timeZone,
            use24Hour: context.attributes.use24Hour
        )
    }
}
