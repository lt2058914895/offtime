import SwiftUI
import SwiftData
import UIKit
import UserNotifications

private let meetingCardCornerRadius: CGFloat = 18

private struct MeetingCardStyle: ViewModifier {
    let isHighlighted: Bool
    let isFinished: Bool

    func body(content: Content) -> some View {
        let background = isHighlighted
            ? Color.orange.opacity(0.16)
            : Color(uiColor: .secondarySystemGroupedBackground)
        let border = isHighlighted
            ? Color.orange.opacity(0.55)
            : Color(uiColor: .separator).opacity(0.18)

        return content
            .opacity(isFinished ? 0.6 : 1)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: meetingCardCornerRadius, style: .continuous))
            .shadow(color: Color.black.opacity(0.04), radius: 4, y: 2)
            .overlay(
                RoundedRectangle(cornerRadius: meetingCardCornerRadius, style: .continuous)
                    .strokeBorder(border, lineWidth: isHighlighted ? 1 : 0.5)
            )
            .contentShape(
                RoundedRectangle(cornerRadius: meetingCardCornerRadius, style: .continuous)
            )
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

private extension View {
    func meetingCardStyle(isHighlighted: Bool, isFinished: Bool) -> some View {
        modifier(
            MeetingCardStyle(
                isHighlighted: isHighlighted,
                isFinished: isFinished
            )
        )
    }
}

/// 已安排会议列表：展示用户明确安排后的会议，支持滑动删除。
struct MeetingListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var appEnvironment: AppEnvironment
    @EnvironmentObject private var cityDataCoordinator: CityDataCoordinator
    @EnvironmentObject private var actionSheetPresenter: AppActionSheetPresenter
    @Query(sort: \MeetingModel.startDate, order: .reverse) private var meetings: [MeetingModel]
    @State private var statusFilter: MeetingStatus = .upcoming
    @State private var isAppeared = false
    @State private var actionSelection: MeetingActionSelection?
    @State private var pendingEditSelection: MeetingEditSelection?
    @State private var editSelection: MeetingEditSelection?
    @State private var notificationAuthorizationStatus: UNAuthorizationStatus?
    let highlightMeetingID: UUID?

    init(highlightMeetingID: UUID? = nil) {
        self.highlightMeetingID = highlightMeetingID
    }

    private let timezoneService = TimezoneService.shared

    private enum MeetingStatus: String, CaseIterable, Identifiable {
        case upcoming, finished
        var id: String { rawValue }
    }

    /// 按天分组的会议 Section
    private struct MeetingDaySection: Identifiable {
        let id: Int
        let title: String
        let items: [MeetingDisplayItem]
        let isToday: Bool
    }

    private struct MeetingDisplayItem: Identifiable {
        let meeting: MeetingModel
        let occurrenceStart: Date
        var id: UUID { meeting.id }
    }

    private struct MeetingActionSelection: Identifiable {
        let id: UUID
        let meeting: MeetingModel
        let payload: MeetingSharePayload
        let canEdit: Bool
        let isFinished: Bool
    }

    private struct MeetingEditSelection: Identifiable {
        let id: UUID
        let meeting: MeetingModel
        let payload: MeetingSharePayload
    }

    private var use24Hour: Bool {
        appEnvironment.settings.use24Hour
    }

    private var now: Date {
        appEnvironment.currentDate
    }

    private var shouldRunMinuteClock: Bool {
        scenePhase == .active && isAppeared
    }

    private var displayedMeetings: [MeetingModel] {
        meetings.filter { $0.scheduleSource == .inAppReminder }
    }

    private var notificationPermissionUnavailable: Bool {
        switch notificationAuthorizationStatus {
        case .denied, .notDetermined:
            return true
        default:
            return false
        }
    }

    private var shouldShowNotificationPermissionBanner: Bool {
        guard notificationPermissionUnavailable else { return false }
        return displayedMeetings.contains { meeting in
            guard meeting.reminderLeadTimeMinutes != nil else { return false }
            return meeting.nextOccurrence(after: now) != nil
        }
    }

    private var notificationPermissionBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "bell.slash.fill")
                .font(.body)
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "meeting.list.notificationPermission.title"))
                    .font(.subheadline.weight(.semibold))

                Text(String(localized: "meeting.list.notificationPermission.subtitle"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button(String(localized: "meeting.share.save.settings.action")) {
                openSettings()
            }
            .font(.caption.weight(.semibold))
        }
        .padding(12)
        .background(Color.orange.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    var body: some View {
        Group {
            if displayedMeetings.isEmpty {
                ContentUnavailableView(
                    String(localized: "meeting.list.empty.title"),
                    systemImage: "calendar.badge.clock",
                    description: Text(String(localized: "meeting.list.empty"))
                )
            } else {
                VStack(spacing: 0) {
                    if shouldShowNotificationPermissionBanner {
                        notificationPermissionBanner
                    }

                    Picker(String(localized: "meeting.list.filter.title"), selection: $statusFilter) {
                        Text(String(localized: "meeting.list.filter.upcoming")).tag(MeetingStatus.upcoming)
                        Text(String(localized: "meeting.list.filter.finished")).tag(MeetingStatus.finished)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    if sections.isEmpty {
                        ContentUnavailableView(
                            String(localized: "meeting.list.filter.empty"),
                            systemImage: "calendar"
                        )
                    } else {
                        List {
                            Text(String(localized: "meeting.list.hint"))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity)
                                .multilineTextAlignment(.center)
                                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 6, trailing: 16))
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)

                            ForEach(sections) { section in
                                Section {
                                    ForEach(section.items) { item in
                                        row(
                                            for: item.meeting,
                                            occurrenceStart: item.occurrenceStart,
                                            isFinished: statusFilter == .finished
                                        )
                                    }
                                } header: {
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Spacer(minLength: 0)

                                        Text(section.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(Color.primary.opacity(0.72))

                                        if section.isToday {
                                            cardBadge(
                                                String(localized: "meeting.date.today"),
                                                background: .green
                                            )
                                        }

                                        Spacer(minLength: 0)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .textCase(nil)
                                }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                        .background(Color(uiColor: .systemGroupedBackground))
                    }
                }
                .appCentered(
                    maxWidth: AppPageWidth.content,
                    iphoneMaxWidth: 820
                )
                .background(Color(uiColor: .systemGroupedBackground))
            }
        }
        .navigationTitle(String(localized: "meeting.list.title"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            AppToolbarItem(placement: .navigationBarLeading) {
                AppNavigationIconButton(
                    systemImage: "chevron.left",
                    accessibilityLabel: String(localized: "common.back"),
                    action: { dismiss() }
                )
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            isAppeared = true
            updateMinuteClock()
            refreshNotificationAuthorizationStatus()
            if let highlightMeetingID,
               let meeting = displayedMeetings.first(where: { $0.id == highlightMeetingID }) {
                statusFilter = meeting.nextOccurrence(after: appEnvironment.currentDate) != nil
                    ? .upcoming
                    : .finished
            }
        }
        .onDisappear {
            isAppeared = false
            updateMinuteClock()
        }
        .onChange(of: scenePhase) { _, _ in
            updateMinuteClock()
            if scenePhase == .active {
                refreshNotificationAuthorizationStatus()
            }
        }
        .sheet(
            item: $actionSelection,
            onDismiss: {
                if let pendingEditSelection {
                    editSelection = pendingEditSelection
                    self.pendingEditSelection = nil
                }
            }
        ) { selection in
            MeetingShareSheet(
                payload: selection.payload,
                showsCalendarFileAction: !selection.isFinished,
                onEdit: selection.canEdit ? {
                    pendingEditSelection = MeetingEditSelection(
                        id: selection.meeting.id,
                        meeting: selection.meeting,
                        payload: selection.payload
                    )
                } : nil,
                liveActivityMeeting: selection.isFinished
                    || !MeetingLiveActivityService.supportsLiveActivity(for: selection.meeting)
                    ? nil
                    : selection.meeting
            )
        }
        .sheet(item: $editSelection) { selection in
            MeetingScheduleSheet(
                payload: selection.payload,
                editingMeeting: selection.meeting
            ) {}
        }
    }

    private var sections: [MeetingDaySection] {
        let isUpcoming = statusFilter == .upcoming
        var grouped: [Int: [MeetingDisplayItem]] = [:]
        for meeting in displayedMeetings {
            let occurrenceStart = isUpcoming
                ? meeting.nextOccurrence(after: now)
                : meeting.lastFinishedOccurrence(before: now)
            guard let occurrenceStart else { continue }
            let item = MeetingDisplayItem(
                meeting: meeting,
                occurrenceStart: occurrenceStart
            )
            grouped[
                dayKey(
                    for: occurrenceStart,
                    timezoneId: meeting.localTimezoneId
                ),
                default: []
            ].append(item)
        }
        return grouped.keys.sorted(by: isUpcoming ? { $0 < $1 } : { $0 > $1 }).compactMap { key in
            let items = grouped[key] ?? []
            guard let first = items.min(by: {
                $0.occurrenceStart < $1.occurrenceStart
            }) else {
                return nil
            }
            return MeetingDaySection(
                id: key,
                title: dateText(
                    first.occurrenceStart,
                    timezoneId: first.meeting.localTimezoneId
                ),
                items: items.sorted(by: isUpcoming
                    ? { $0.occurrenceStart < $1.occurrenceStart }
                    : { $0.occurrenceStart > $1.occurrenceStart }
                ),
                isToday: isMeetingToday(
                    first.occurrenceStart,
                    timezoneId: first.meeting.localTimezoneId
                )
            )
        }
    }

    /// 会议开始时间在自身本地时区下的日历日序号（年月日，可比较排序）。
    private func dayKey(for date: Date, timezoneId: String) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timezoneId) ?? .current
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return (components.year ?? 0) * 10000 + (components.month ?? 0) * 100 + (components.day ?? 0)
    }

    private func row(
        for meeting: MeetingModel,
        occurrenceStart: Date,
        isFinished: Bool
    ) -> some View {
        let end = occurrenceStart.addingTimeInterval(Double(meeting.durationMinutes) * 60)
        let isHighlighted = meeting.id == highlightMeetingID
        let meetingDateTime = localDateTimeParts(
            start: occurrenceStart,
            end: end,
            timezoneId: meeting.localTimezoneId
        )
        let resolvedParticipants = participants(for: meeting)
        let title = displayTitle(for: meeting)
        let notes = meeting.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let reminder = isFinished
            ? nil
            : meeting.reminderLeadTimeMinutes.map {
                MeetingScheduleText.reminder(for: $0)
            }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)

                Spacer(minLength: 8)

                if let recurrence = meeting.recurrence {
                    cardBadge(
                        recurrence.frequency.localizedShortTitle,
                        background: .teal
                    )
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(maxWidth: .infinity)

            if !notes.isEmpty {
                Text(notes)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary.opacity(0.82))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .center, spacing: 8) {
                Text(meetingDateTime.time)
                    .font(.headline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(isFinished ? Color.secondary : Color.primary)
                    .layoutPriority(1)

                Spacer(minLength: 8)

                if let reminder {
                    HStack(spacing: 3) {
                        Image(systemName: "bell")
                        Text(reminder)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityElement(children: .combine)
                }
            }

            if !resolvedParticipants.isEmpty {
                Divider()

                VStack(spacing: 8) {
                    ForEach(Array(resolvedParticipants.enumerated()), id: \.offset) { item in
                        cityTimeRow(item.element, start: occurrenceStart, end: end)
                    }
                }
            }
        }
        .meetingCardStyle(isHighlighted: isHighlighted, isFinished: isFinished)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                presentDeleteActionSheet(for: meeting)
            } label: {
                Label(
                    String(localized: "meeting.list.delete"),
                    systemImage: "trash"
                )
            }
        }
        .onTapGesture {
            openSchedule(meeting)
        }
    }

    private func presentDeleteActionSheet(for meeting: MeetingModel) {
        actionSheetPresenter.present(
            AppActionSheetConfiguration(
                title: String(localized: "meeting.list.delete.confirm.title"),
                message: deleteMessage(for: meeting),
                actions: [
                    AppActionSheetAction(
                        title: String(localized: "meeting.list.delete"),
                        kind: .destructive
                    ) {
                        deleteMeeting(meeting)
                    }
                ],
                cancelTitle: String(localized: "common.cancel")
            )
        )
    }

    private func displayTitle(for meeting: MeetingModel) -> String {
        let customTitle = meeting.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !customTitle.isEmpty {
            return customTitle
        }

        let cityNames = meeting.participantNames.enumerated().compactMap { index, cityName -> String? in
            guard !cityName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            let cityEn = index < meeting.participantEnNames.count
                ? meeting.participantEnNames[index]
                : cityName
            return CityDisplay.primaryName(
                cityName: cityName,
                cityEn: cityEn,
                customName: meeting.participantCustomName(at: index)
            )
        }
        if !cityNames.isEmpty {
            return cityNames.joined(
                separator: String(localized: "meeting.slots.constraints.join")
            )
        }
        return String(localized: "meeting.ics.summary.empty")
    }

    private func deleteMessage(for meeting: MeetingModel) -> String {
        var lines = [fullRangeText(for: meeting)]
        if meeting.recurrence != nil {
            lines.append(String(localized: "meeting.list.delete.recurrence.note"))
        }
        return lines.joined(separator: "\n")
    }

    private func deleteMeeting(_ meeting: MeetingModel) {
        Task { @MainActor in
            await MeetingReminderService.shared.cancel(for: meeting.id)
            await MeetingLiveActivityService.shared.end(for: meeting.id)
            modelContext.delete(meeting)
            if (try? modelContext.save()) != nil {
                CloudDataSyncInvalidation.post(
                    .meeting,
                    ids: [meeting.id]
                )
            }
        }
    }

    private func openSchedule(_ meeting: MeetingModel) {
        let resolvedParticipants = participants(for: meeting)
        let nextOccurrence = meeting.nextOccurrence(after: now)
        let finishedOccurrence = nextOccurrence == nil
            ? meeting.lastFinishedOccurrence(before: now)
            : nil
        let displayStart = nextOccurrence
            ?? finishedOccurrence
            ?? meeting.startDate
        actionSelection = MeetingActionSelection(
            id: meeting.id,
            meeting: meeting,
            payload: makePayload(
                for: meeting,
                startDate: displayStart,
                participants: resolvedParticipants
            ),
            canEdit: nextOccurrence != nil,
            isFinished: nextOccurrence == nil
        )
    }

    private func isMeetingToday(_ date: Date, timezoneId: String) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timezoneId) ?? .current
        return calendar.isDate(date, inSameDayAs: now)
    }

    private func cardBadge(_ text: String, background: Color) -> some View {
        Text(text)
        .font(.caption2.weight(.semibold))
        .foregroundColor(.white)
        .lineLimit(1)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(background)
        .clipShape(Capsule())
    }

    private func cityTimeRow(
        _ participant: MeetingCalendarParticipant,
        start: Date,
        end: Date
    ) -> some View {
        let cityName = CityDisplay.primaryName(
            cityName: participant.cityName,
            cityEn: participant.cityEn,
            customName: participant.customName
        )
        let secondaryCityName = CityDisplay.secondaryName(
            cityName: participant.cityName,
            cityEn: participant.cityEn,
            customName: participant.customName
        )
        let dateTime = participant.timezoneId.flatMap { timezoneId -> (date: String, time: String)? in
            guard TimeZone(identifier: timezoneId) != nil else { return nil }
            return localDateTimeParts(start: start, end: end, timezoneId: timezoneId)
        }

        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(cityName)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if let secondaryCityName {
                    Text(secondaryCityName)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 8)

            if let dateTime {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(dateTime.date)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)

                        Text(dateTime.time)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(dateTime.date)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2)

                        Text(dateTime.time)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
            } else {
                Text(verbatim: "—")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.secondary)
            }
        }
    }

    private func makePayload(
        for meeting: MeetingModel,
        startDate: Date,
        participants: [MeetingCalendarParticipant]
    ) -> MeetingSharePayload {
        MeetingSharePayload(
            event: MeetingCalendarEvent(
                uid: meeting.id.uuidString,
                startDate: startDate,
                durationMinutes: meeting.durationMinutes,
                localTimezoneId: meeting.localTimezoneId,
                participants: participants,
                recurrence: meeting.recurrence
            ),
            use24Hour: use24Hour,
            title: displayTitle(for: meeting),
            notes: meeting.notes
        )
    }

    private func participants(for meeting: MeetingModel) -> [MeetingCalendarParticipant] {
        let storedTimezoneIds = meeting.participantTimezoneIds ?? []
        if storedTimezoneIds.count == meeting.participantNames.count,
           storedTimezoneIds.allSatisfy({ TimeZone(identifier: $0) != nil }) {
            return meeting.participantNames.enumerated().map { index, cityName in
                MeetingCalendarParticipant(
                    cityName: cityName,
                    cityEn: index < meeting.participantEnNames.count
                        ? meeting.participantEnNames[index]
                        : cityName,
                    timezoneId: storedTimezoneIds[index],
                    customName: meeting.participantCustomName(at: index),
                    isLocal: meeting.isLocalParticipant(at: index)
                )
            }
        }

        let savedCities = cityDataCoordinator.cities.map {
            MeetingCityTimezoneCandidate(
                cityName: $0.cityName,
                cityEn: $0.cityEn,
                timezoneId: $0.timezoneId
            )
        }
        let catalogCities = (CityService.allCities() ?? []).map {
            MeetingCityTimezoneCandidate(
                cityName: $0.cityName,
                cityEn: $0.cityEn,
                timezoneId: $0.timezoneId
            )
        }
        let localNames = appEnvironment.settings.currentLocation.cityNames
            ?? (
                name: CurrentLocation.systemTimezoneName(
                    for: meeting.localTimezoneId
                ),
                en: CurrentLocation.systemTimezoneName(
                    for: meeting.localTimezoneId
                )
            )
        let normalizedLocalEnglishName = CityIdentity.normalizedEnglishName(localNames.en)

        return meeting.participantNames.enumerated().map { index, cityName in
            let cityEn = index < meeting.participantEnNames.count
                ? meeting.participantEnNames[index]
                : cityName
            let storedTimezoneId = index < storedTimezoneIds.count
                ? storedTimezoneIds[index]
                : nil
            let validStoredTimezoneId = storedTimezoneId.flatMap {
                TimeZone(identifier: $0) != nil ? $0 : nil
            }
            let normalizedEnglishName = CityIdentity.normalizedEnglishName(cityEn)
            let isLocalParticipant = cityName == localNames.name ||
                (!normalizedEnglishName.isEmpty &&
                    normalizedEnglishName == normalizedLocalEnglishName)
            let preferredTimezoneId = isLocalParticipant ? meeting.localTimezoneId : nil

            let resolvedTimezoneId = validStoredTimezoneId
                ?? MeetingCityTimezoneResolver.timezoneId(
                    cityName: cityName,
                    cityEn: cityEn,
                    candidates: savedCities,
                    preferredTimezoneId: preferredTimezoneId
                )
                ?? MeetingCityTimezoneResolver.timezoneId(
                    cityName: cityName,
                    cityEn: cityEn,
                    candidates: catalogCities,
                    preferredTimezoneId: preferredTimezoneId
                )

            return MeetingCalendarParticipant(
                cityName: cityName,
                cityEn: cityEn,
                timezoneId: resolvedTimezoneId,
                customName: meeting.participantCustomName(at: index),
                isLocal: meeting.isLocalParticipant(at: index)
            )
        }
    }

    private func fullRangeText(for meeting: MeetingModel) -> String {
        let end = meeting.startDate.addingTimeInterval(Double(meeting.durationMinutes) * 60)
        let dateTime = localDateTimeParts(
            start: meeting.startDate,
            end: end,
            timezoneId: meeting.localTimezoneId
        )
        return "\(dateTime.date) \(dateTime.time)"
    }

    private func localDateTimeParts(
        start: Date,
        end: Date,
        timezoneId: String
    ) -> (date: String, time: String) {
        let timezone = TimeZone(identifier: timezoneId) ?? .current
        return (
            DateDisplayFormat.dateWithWeekday(start, timezone: timezone),
            DateDisplayFormat.timeRange(
                start: start,
                end: end,
                timezone: timezone,
                use24Hour: use24Hour
            )
        )
    }

    private func dateText(_ date: Date, timezoneId: String) -> String {
        DateDisplayFormat.dateWithWeekday(
            date,
            timezone: TimeZone(identifier: timezoneId) ?? .current
        )
    }

    private func updateMinuteClock() {
        if shouldRunMinuteClock {
            appEnvironment.startMinuteClock()
        } else {
            appEnvironment.stopMinuteClock()
        }
    }

    private func refreshNotificationAuthorizationStatus() {
        Task { @MainActor in
            notificationAuthorizationStatus =
                await MeetingReminderService.shared.notificationAuthorizationStatus()
        }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

}

#Preview {
    MeetingListView()
        .environmentObject(AppEnvironment())
        .environmentObject(CityDataCoordinator())
        .environmentObject(ProAccessService())
        .environmentObject(MeetingAvoidanceService.shared)
        .environmentObject(AppActionSheetPresenter())
}

enum MeetingScheduleText {
    static func reminder(for minutes: Int) -> String {
        let key: String
        switch minutes {
        case 0: key = "meeting.calendar.alert.onTime"
        case 5: key = "meeting.calendar.alert.5"
        case 10: key = "meeting.calendar.alert.10"
        case 15: key = "meeting.calendar.alert.15"
        case 30: key = "meeting.calendar.alert.30"
        case 60: key = "meeting.calendar.alert.60"
        case 120: key = "meeting.calendar.alert.120"
        case 1_440: key = "meeting.calendar.alert.1day"
        case 2_880: key = "meeting.calendar.alert.2days"
        case 10_080: key = "meeting.calendar.alert.1week"
        default:
            return String(
                format: String(localized: "schedule.reminder.minutesBefore"),
                minutes
            )
        }
        return String(localized: String.LocalizationValue(key))
    }
}
