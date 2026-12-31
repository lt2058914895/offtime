import EventKit
import SwiftUI
import SwiftData
import UIKit

struct MeetingScheduleSheet: View {
    let payload: MeetingSharePayload
    let editingMeeting: MeetingModel?
    let onComplete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var proAccessService: ProAccessService
    @EnvironmentObject private var avoidanceService: MeetingAvoidanceService
    @State private var draft: MeetingScheduleDraft
    @State private var alert: MeetingScheduleAlert?
    @State private var conflict: MeetingScheduleConflict?
    @State private var isCheckingConflict = false
    @State private var conflictCheckRevision: UInt64 = 0
    @State private var conflictCheckTask: Task<Void, Never>?
    @State private var isSaving = false
    @State private var isViewActive = false

    init(
        payload: MeetingSharePayload,
        editingMeeting: MeetingModel? = nil,
        onComplete: @escaping () -> Void
    ) {
        self.payload = payload
        self.editingMeeting = editingMeeting
        self.onComplete = onComplete
        let startDate = editingMeeting?.startDate ?? payload.event.startDate
        let durationMinutes = editingMeeting?.durationMinutes ?? payload.event.durationMinutes
        let anchorTimezoneId = editingMeeting?.recurrence?.anchorTimezoneId
            ?? editingMeeting?.localTimezoneId
            ?? payload.event.localTimezoneId
        let proposedLeadTime = editingMeeting?.reminderLeadTimeMinutes ?? 10
        let initialLeadTime = MeetingReminderTiming.isAvailable(
            startDate: startDate,
            durationMinutes: durationMinutes,
            recurrence: editingMeeting?.recurrence,
            leadTimeMinutes: proposedLeadTime
        ) ? proposedLeadTime : nil
        _draft = State(
            initialValue: MeetingScheduleDraft(
                title: editingMeeting?.title ?? MeetingCalendarExportService.summary(for: payload.event),
                startDate: startDate,
                endDate: startDate.addingTimeInterval(
                    Double(durationMinutes) * 60
                ),
                notes: editingMeeting?.notes ?? "",
                leadTimeMinutes: initialLeadTime,
                recurrenceFrequency: editingMeeting?.recurrence?.frequency ?? .none,
                recurrenceAnchorTimezoneId: anchorTimezoneId,
                hasRecurrenceEndDate: editingMeeting?.recurrence?.endDate != nil,
                recurrenceEndDate: editingMeeting?.recurrence?.endDate
                    ?? MeetingScheduleDraft.defaultRecurrenceEndDate(
                        startDate: startDate,
                        timezoneId: anchorTimezoneId
                    )
            )
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let conflict {
                    conflictBanner(conflict)
                }

                MeetingScheduleForm(
                    draft: draft,
                    displayTimezone: TimeZone(
                        identifier: payload.event.localTimezoneId
                    ) ?? .current,
                    recurrenceAnchorName: recurrenceAnchorName,
                    onRecurrenceChanged: {
                        scheduleConflictRefresh()
                    }
                )
            }
            .safeAreaInset(edge: .bottom) {
                bottomActionBar
            }
            .navigationTitle(
                String(
                    localized: editingMeeting == nil
                        ? "meeting.calendar.editor.title"
                        : "meeting.schedule.edit.title"
                )
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                AppToolbarItem(placement: .topBarLeading) {
                    AppNavigationIconButton(
                        systemImage: "chevron.left",
                        accessibilityLabel: String(localized: "common.back"),
                        isEnabled: !isSaving,
                        action: { dismiss() }
                    )
                }
            }
            .alert(
                alert?.title ?? "",
                isPresented: Binding(
                    get: { alert != nil },
                    set: { if !$0 { alert = nil } }
                ),
                presenting: alert
            ) { alert in
                if alert.showsSettingsAction {
                    Button(String(localized: "meeting.share.save.settings.action")) {
                        openSettings()
                    }
                }
                Button(String(localized: "common.ok"), role: .cancel) {}
            } message: { alert in
                Text(alert.message)
            }
        }
        .onAppear {
            isViewActive = true
            revalidateAvoidanceAccessAndRefreshConflict()
        }
        .onDisappear {
            isViewActive = false
            cancelConflictRefresh()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                revalidateAvoidanceAccessAndRefreshConflict(
                    refreshingCalendar: true
                )
            } else {
                cancelConflictRefresh()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            Task { @MainActor in
                await MeetingCalendarService.shared.invalidateBusyIntervalCache()
                guard shouldCheckConflicts else { return }
                revalidateAvoidanceAccessAndRefreshConflict(
                    debounced: true,
                    refreshingCalendar: true
                )
            }
        }
        .onChange(of: proAccessService.isUnlocked) { _, _ in
            revalidateAvoidanceAccessAndRefreshConflict()
        }
        .onChange(of: avoidanceService.isPreferenceEnabled) { _, _ in
            scheduleConflictRefresh()
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isSaving)
    }

    private var bottomActionBar: some View {
        Group {
            if editingMeeting == nil {
                Button {
                    createSchedule()
                } label: {
                    HStack(spacing: 6) {
                        if isSaving {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(String(localized: "meeting.schedule.action.inAppReminder"))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(
                        Color.accentColor,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isSaving || isCheckingConflict || conflict != nil)
            } else {
                Button {
                    saveEditedSchedule()
                } label: {
                    HStack(spacing: 6) {
                        if isSaving {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(String(localized: "meeting.schedule.saveChanges"))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(
                        Color.accentColor,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isSaving || isCheckingConflict || conflict != nil)
            }
        }
        .padding(.vertical, 10)
        .appCentered(
            maxWidth: AppPageWidth.content,
            iphoneMaxWidth: 760,
            horizontalPadding: 16
        )
        .background(.bar)
    }

    private func conflictBanner(_ conflict: MeetingScheduleConflict) -> some View {
        let content: (title: String, message: String)
        switch conflict {
        case .inAppReminder(let meeting):
            let title = meeting.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let displayTitle = title.isEmpty
                ? meeting.participantNames.enumerated().map { index, cityName in
                    let cityEn = index < meeting.participantEnNames.count
                        ? meeting.participantEnNames[index]
                        : cityName
                    return CityDisplay.primaryName(
                        cityName: cityName,
                        cityEn: cityEn,
                        customName: meeting.participantCustomName(at: index)
                    )
                }.joined(
                    separator: String(localized: "meeting.slots.constraints.join")
                )
                : title
            content = (
                String(localized: "meeting.schedule.conflict.title"),
                String(
                    format: String(localized: "meeting.schedule.conflict.inAppReminder"),
                    displayTitle
                )
            )
        case .systemCalendar:
            content = (
                String(localized: "meeting.schedule.conflict.systemCalendar.title"),
                String(localized: "meeting.schedule.conflict.systemCalendar")
            )
        }

        return VStack(alignment: .leading, spacing: 4) {
            Label(
                content.title,
                systemImage: "exclamationmark.circle.fill"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.orange)

            Text(content.message)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.10))
    }

    private func createSchedule() {
        guard !isSaving, !isCheckingConflict, conflict == nil else { return }
        guard draft.endDate > draft.startDate else {
            alert = MeetingScheduleAlert(
                title: String(localized: "meeting.schedule.failed.title"),
                message: String(localized: "meeting.schedule.error.invalidTime")
            )
            return
        }

        let durationMinutes = max(
            1,
            Int(draft.endDate.timeIntervalSince(draft.startDate) / 60)
        )
        let recurrence = draft.makeRecurrence()
        let event = MeetingCalendarEvent(
            uid: payload.event.uid,
            startDate: draft.startDate,
            durationMinutes: durationMinutes,
            localTimezoneId: payload.event.localTimezoneId,
            participants: payload.event.participants,
            recurrence: recurrence
        )

        startConflictCheck(
            for: event,
            excluding: nil,
            debounced: false,
            refreshingCalendar: false
        ) { detectedConflict in
            if let detectedConflict {
                alert = MeetingScheduleAlert(
                    title: String(localized: "meeting.add.conflict.title"),
                    message: detectedConflict.alertMessage
                )
                return
            }
            guard validateReminderTiming() else { return }
            createInAppSchedule(event: event)
        }
    }

    private func saveEditedSchedule() {
        guard let editingMeeting,
              editingMeeting.scheduleSource == .inAppReminder,
              !isSaving,
              !isCheckingConflict,
              conflict == nil else {
            return
        }
        guard validateReminderTiming() else { return }
        let durationMinutes = editingMeeting.durationMinutes
        let event = MeetingCalendarEvent(
            uid: editingMeeting.id.uuidString,
            startDate: editingMeeting.startDate,
            durationMinutes: durationMinutes,
            localTimezoneId: editingMeeting.localTimezoneId,
            participants: payload.event.participants,
            recurrence: draft.makeRecurrence()
        )
        startConflictCheck(
            for: event,
            excluding: editingMeeting.id,
            debounced: false,
            refreshingCalendar: false
        ) { detectedConflict in
            if let detectedConflict {
                alert = MeetingScheduleAlert(
                    title: String(localized: "meeting.schedule.saveFailed.title"),
                    message: detectedConflict.alertMessage
                )
                return
            }
            isSaving = true
            Task { @MainActor in
                defer { isSaving = false }
                await saveEditedInAppSchedule(
                    editingMeeting,
                    event: event
                )
            }
        }
    }

    private func saveEditedInAppSchedule(
        _ editingMeeting: MeetingModel,
        event: MeetingCalendarEvent
    ) async {
        let candidate = editedMeetingCandidate(
            from: editingMeeting,
            event: event
        )

        do {
            _ = try await MeetingReminderService.shared.schedule(
                for: candidate
            )
        } catch let error as MeetingReminderServiceError {
            alert = MeetingScheduleAlert(
                title: String(localized: "meeting.schedule.saveFailed.title"),
                message: error.localizedDescription,
                showsSettingsAction: error.requiresSettingsAction
            )
            return
        } catch {
            alert = MeetingScheduleAlert(
                title: String(localized: "meeting.schedule.saveFailed.title"),
                message: String(localized: "meeting.schedule.error.saveFailed")
            )
            return
        }

        editingMeeting.title = candidate.title
        editingMeeting.notes = candidate.notes
        editingMeeting.reminderLeadTimeMinutes = candidate.reminderLeadTimeMinutes
        editingMeeting.notificationIdentifier = nil
        editingMeeting.recurrence = candidate.recurrence
        editingMeeting.participantNames = candidate.participantNames
        editingMeeting.participantEnNames = candidate.participantEnNames
        editingMeeting.participantTimezoneIds = candidate.participantTimezoneIds
        editingMeeting.participantCustomNames = candidate.participantCustomNames
        editingMeeting.participantLocalFlags = candidate.participantLocalFlags
        editingMeeting.updatedAt = Date()

        do {
            try modelContext.save()
            CloudDataSyncInvalidation.post(
                .meeting,
                ids: [editingMeeting.id]
            )
            await MeetingLiveActivityService.shared.updateIfActive(for: editingMeeting)
            finish()
        } catch {
            await MeetingReminderService.shared.cancel(for: editingMeeting.id)
            modelContext.rollback()
            _ = try? await MeetingReminderService.shared.schedule(for: editingMeeting)
            alert = MeetingScheduleAlert(
                title: String(localized: "meeting.schedule.saveFailed.title"),
                message: String(localized: "meeting.schedule.error.saveFailed")
            )
        }
    }

    private func validateReminderTiming() -> Bool {
        guard let leadTimeMinutes = draft.leadTimeMinutes,
              !MeetingReminderTiming.isAvailable(
                  startDate: draft.startDate,
                  durationMinutes: max(
                      1,
                      Int(draft.endDate.timeIntervalSince(draft.startDate) / 60)
                  ),
                  recurrence: draft.makeRecurrence(),
                  leadTimeMinutes: leadTimeMinutes
              ) else {
            return true
        }
        alert = MeetingScheduleAlert(
            title: String(localized: "meeting.reminder.invalid.title"),
            message: String(localized: "meeting.reminder.error.timePassed")
        )
        return false
    }

    private func editedMeetingCandidate(
        from meeting: MeetingModel,
        event: MeetingCalendarEvent
    ) -> MeetingModel {
        let trimmedTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmedTitle.isEmpty
            ? MeetingCalendarExportService.summary(for: event)
            : trimmedTitle
        let notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return MeetingModel(
            id: meeting.id,
            startDate: meeting.startDate,
            durationMinutes: meeting.durationMinutes,
            localTimezoneId: meeting.localTimezoneId,
            participantNames: event.participants.map(\.cityName),
            participantEnNames: event.participants.map(\.cityEn),
            participantTimezoneIds: event.participants.map { $0.timezoneId ?? "" },
            participantCustomNames: event.participants.map { $0.customName ?? "" },
            participantLocalFlags: event.participants.map(\.isLocal),
            createdAt: meeting.createdAt,
            title: title,
            notes: notes.isEmpty ? nil : notes,
            reminderLeadTimeMinutes: draft.leadTimeMinutes,
            scheduleSource: .inAppReminder,
            calendarIntegrationKey: nil,
            recurrence: event.recurrence
        )
    }

    private func createInAppSchedule(event: MeetingCalendarEvent) {
        guard !isSaving else { return }
        isSaving = true

        Task { @MainActor in
            defer { isSaving = false }

            let meeting = makeMeeting(event: event)
            var didScheduleNotification = false

            do {
                _ = try await MeetingReminderService.shared.schedule(
                    for: meeting
                )
                didScheduleNotification = true
                modelContext.insert(meeting)
                try modelContext.save()
                CloudDataSyncInvalidation.post(
                    .meeting,
                    ids: [meeting.id]
                )
                finish()
            } catch let error as MeetingReminderServiceError {
                alert = MeetingScheduleAlert(
                    title: String(localized: "meeting.schedule.failed.title"),
                    message: error.localizedDescription,
                    showsSettingsAction: error.requiresSettingsAction
                )
            } catch {
                if didScheduleNotification {
                    await MeetingReminderService.shared.cancel(for: meeting.id)
                }
                modelContext.rollback()
                alert = MeetingScheduleAlert(
                    title: String(localized: "meeting.schedule.failed.title"),
                    message: String(localized: "meeting.schedule.error.createFailed")
                )
            }
        }
    }

    private func makeMeeting(
        event: MeetingCalendarEvent
    ) -> MeetingModel {
        let trimmedTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmedTitle.isEmpty
            ? MeetingCalendarExportService.summary(for: event)
            : trimmedTitle
        return MeetingModel(
            startDate: event.startDate,
            durationMinutes: event.durationMinutes,
            localTimezoneId: event.localTimezoneId,
            participantNames: event.participants.map(\.cityName),
            participantEnNames: event.participants.map(\.cityEn),
            participantTimezoneIds: event.participants.map { $0.timezoneId ?? "" },
            participantCustomNames: event.participants.map { $0.customName ?? "" },
            participantLocalFlags: event.participants.map(\.isLocal),
            title: title,
            notes: draft.notes.isEmpty ? nil : draft.notes,
            reminderLeadTimeMinutes: draft.leadTimeMinutes,
            scheduleSource: .inAppReminder,
            notificationIdentifier: nil,
            calendarIntegrationKey: nil,
            recurrence: event.recurrence
        )
    }

    private func currentDraftEvent() -> MeetingCalendarEvent? {
        guard draft.endDate > draft.startDate else { return nil }
        let durationMinutes = max(
            1,
            Int(draft.endDate.timeIntervalSince(draft.startDate) / 60)
        )
        return MeetingCalendarEvent(
            uid: payload.event.uid,
            startDate: draft.startDate,
            durationMinutes: durationMinutes,
            localTimezoneId: payload.event.localTimezoneId,
            participants: payload.event.participants,
            recurrence: draft.makeRecurrence()
        )
    }

    private func scheduleConflictRefresh(
        debounced: Bool = false,
        refreshingCalendar: Bool = false
    ) {
        guard let event = currentDraftEvent() else {
            cancelConflictRefresh()
            conflict = nil
            return
        }
        startConflictCheck(
            for: event,
            excluding: editingMeeting?.id,
            debounced: debounced,
            refreshingCalendar: refreshingCalendar
        ) { _ in }
    }

    private func startConflictCheck(
        for event: MeetingCalendarEvent,
        excluding excludedID: UUID?,
        debounced: Bool,
        refreshingCalendar: Bool,
        completion: @escaping @MainActor @Sendable (MeetingScheduleConflict?) -> Void
    ) {
        conflictCheckTask?.cancel()
        conflictCheckTask = nil
        conflictCheckRevision &+= 1
        let revision = conflictCheckRevision

        conflict = nil
        isCheckingConflict = false
        guard shouldCheckConflicts else { return }
        isCheckingConflict = true
        conflictCheckTask = Task { @MainActor in
            if debounced {
                do {
                    try await Task.sleep(for: .milliseconds(180))
                } catch {
                    return
                }
            }
            guard !Task.isCancelled, shouldCheckConflicts else { return }

            let detectedConflict = await detectConflict(
                for: event,
                excluding: excludedID,
                refreshingCalendar: refreshingCalendar
            )
            guard shouldCheckConflicts,
                  !Task.isCancelled,
                  revision == conflictCheckRevision else {
                return
            }

            conflict = detectedConflict
            isCheckingConflict = false
            completion(detectedConflict)
        }
    }

    private func cancelConflictRefresh() {
        conflictCheckTask?.cancel()
        conflictCheckTask = nil
        conflictCheckRevision &+= 1
        isCheckingConflict = false
    }

    private var shouldCheckConflicts: Bool {
        isViewActive && scenePhase == .active
    }

    private var isAvoidExistingSchedulesEnabled: Bool {
        avoidanceService.isEffectivelyEnabled(
            isProUnlocked: proAccessService.isUnlocked
        )
    }

    private func revalidateAvoidanceAccessAndRefreshConflict(
        debounced: Bool = false,
        refreshingCalendar: Bool = false
    ) {
        guard shouldCheckConflicts else { return }
        if avoidanceService.revalidateCalendarAccess(
            isProUnlocked: proAccessService.isUnlocked
        ) == .accessRevoked {
            alert = .calendarFullAccessRequired
        }
        scheduleConflictRefresh(
            debounced: debounced,
            refreshingCalendar: refreshingCalendar
        )
    }

    @MainActor
    private func detectConflict(
        for event: MeetingCalendarEvent,
        excluding excludedID: UUID?,
        refreshingCalendar: Bool
    ) async -> MeetingScheduleConflict? {
        let now = Date()
        let horizonEnd = max(now, event.startDate)
            .addingTimeInterval(366 * 24 * 60 * 60)
        let candidate = MeetingBusyScheduleSource(
            id: excludedID ?? UUID(),
            startDate: event.startDate,
            durationMinutes: event.durationMinutes,
            recurrence: event.recurrence
        )

        let existingMeetings = (try? modelContext.fetch(FetchDescriptor<MeetingModel>())) ?? []
        let existingSources = existingMeetings.compactMap { meeting -> MeetingBusyScheduleSource? in
            guard meeting.id != excludedID,
                  meeting.scheduleSource == .inAppReminder,
                  meeting.durationMinutes > 0 else {
                return nil
            }
            return MeetingBusyScheduleSource(
                id: meeting.id,
                startDate: meeting.startDate,
                durationMinutes: meeting.durationMinutes,
                recurrence: meeting.recurrence
            )
        }

        let evaluation = await Task.detached(priority: .userInitiated) {
            MeetingBusyIntervalCalculator.evaluate(
                candidate: candidate,
                against: existingSources,
                from: now,
                to: horizonEnd
            )
        }.value
        guard !Task.isCancelled else { return nil }

        if let conflictingID = evaluation.firstOverlappingSourceID,
           let meeting = existingMeetings.first(where: { $0.id == conflictingID }) {
            return .inAppReminder(meeting)
        }

        guard isAvoidExistingSchedulesEnabled,
              MeetingCalendarService.shared.accessStatus.canReadEvents,
              let queryStart = evaluation.candidateIntervals.first?.startDate,
              let queryEnd = evaluation.candidateIntervals.map(\.endDate).max(),
              queryStart < queryEnd else {
            return nil
        }

        let calendarBusyIntervals: [MeetingBusyInterval]
        if refreshingCalendar {
            calendarBusyIntervals = await MeetingCalendarService.shared.refreshBusyIntervals(
                from: queryStart,
                to: queryEnd
            )
        } else {
            calendarBusyIntervals = await MeetingCalendarService.shared.busyIntervals(
                from: queryStart,
                to: queryEnd
            )
        }
        guard !Task.isCancelled else { return nil }

        return MeetingBusyIntervalCalculator.overlaps(
            evaluation.candidateIntervals,
            calendarBusyIntervals
        ) ? .systemCalendar : nil
    }

    private func finish() {
        onComplete()
        dismiss()
    }

    private var recurrenceAnchorName: String {
        let timezoneId = draft.recurrenceAnchorTimezoneId
        if let participant = payload.event.participants.first(where: {
            $0.timezoneId == timezoneId
        }) {
            return CityDisplay.primaryName(
                cityName: participant.cityName,
                cityEn: participant.cityEn,
                customName: participant.customName
            )
        }
        return CurrentLocation.systemTimezoneName(for: timezoneId)
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

@MainActor
@Observable
private final class MeetingScheduleDraft {
    var title: String
    var startDate: Date
    var endDate: Date
    var notes: String
    var leadTimeMinutes: Int?
    var recurrenceFrequency: MeetingRecurrenceFrequency
    var recurrenceAnchorTimezoneId: String
    var hasRecurrenceEndDate: Bool
    var recurrenceEndDate: Date

    init(
        title: String,
        startDate: Date,
        endDate: Date,
        notes: String,
        leadTimeMinutes: Int?,
        recurrenceFrequency: MeetingRecurrenceFrequency = .none,
        recurrenceAnchorTimezoneId: String,
        hasRecurrenceEndDate: Bool = false,
        recurrenceEndDate: Date
    ) {
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.notes = notes
        self.leadTimeMinutes = leadTimeMinutes
        self.recurrenceFrequency = recurrenceFrequency
        self.recurrenceAnchorTimezoneId = recurrenceAnchorTimezoneId
        self.hasRecurrenceEndDate = hasRecurrenceEndDate
        self.recurrenceEndDate = recurrenceEndDate
    }

    func makeRecurrence() -> MeetingRecurrence? {
        guard recurrenceFrequency != .none else { return nil }
        let endDate = hasRecurrenceEndDate
            ? MeetingRecurrenceCalculator.endOfDay(
                max(recurrenceEndDate, startDate),
                timezoneId: recurrenceAnchorTimezoneId
            )
            : nil
        return MeetingRecurrence(
            frequency: recurrenceFrequency,
            anchorTimezoneId: recurrenceAnchorTimezoneId,
            endDate: endDate
        )
    }

    static func defaultRecurrenceEndDate(
        startDate: Date,
        timezoneId: String
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timezoneId) ?? .current
        return calendar.date(byAdding: .weekOfYear, value: 12, to: startDate)
            ?? startDate
    }
}

private struct MeetingScheduleForm: View {
    @Bindable var draft: MeetingScheduleDraft
    let displayTimezone: TimeZone
    let recurrenceAnchorName: String
    let onRecurrenceChanged: () -> Void
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case title
        case notes
    }

    private var alertOptions: [(minutes: Int?, title: String)] {
        [
            (nil, String(localized: "meeting.calendar.alert.none")),
            (0, String(localized: "meeting.calendar.alert.onTime")),
            (5, String(localized: "meeting.calendar.alert.5")),
            (10, String(localized: "meeting.calendar.alert.10")),
            (15, String(localized: "meeting.calendar.alert.15")),
            (30, String(localized: "meeting.calendar.alert.30")),
            (60, String(localized: "meeting.calendar.alert.60")),
            (120, String(localized: "meeting.calendar.alert.120")),
            (1_440, String(localized: "meeting.calendar.alert.1day")),
            (2_880, String(localized: "meeting.calendar.alert.2days")),
            (10_080, String(localized: "meeting.calendar.alert.1week"))
        ]
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    TextField(
                        String(localized: "meeting.calendar.field.title"),
                        text: $draft.title
                    )
                    .focused($focusedField, equals: .title)
                    .submitLabel(.done)
                    .onSubmit {
                        focusedField = nil
                    }

                    if focusedField == .title, !draft.title.isEmpty {
                        Button {
                            draft.title = ""
                            focusedField = .title
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.body)
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "common.clear"))
                    }
                }
            }

            Section {
                DatePicker(
                    String(localized: "meeting.calendar.field.start"),
                    selection: $draft.startDate,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .datePickerStyle(.compact)
                .allowsHitTesting(false)

                DatePicker(
                    String(localized: "meeting.calendar.field.end"),
                    selection: $draft.endDate,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .datePickerStyle(.compact)
                .allowsHitTesting(false)
            }

            Section {
                Picker(
                    String(localized: "meeting.calendar.field.recurrence"),
                    selection: $draft.recurrenceFrequency
                ) {
                    ForEach(MeetingRecurrenceFrequency.allCases) { frequency in
                        Text(frequency.localizedTitle).tag(frequency)
                    }
                }

                if draft.recurrenceFrequency != .none {
                    Toggle(
                        String(localized: "meeting.calendar.field.recurrenceEndToggle"),
                        isOn: $draft.hasRecurrenceEndDate
                    )

                    if draft.hasRecurrenceEndDate {
                        DatePicker(
                            String(localized: "meeting.calendar.field.recurrenceEnd"),
                            selection: $draft.recurrenceEndDate,
                            in: minimumRecurrenceEndDate...,
                            displayedComponents: .date
                        )
                        .onChange(of: draft.recurrenceEndDate) { _, _ in
                            onRecurrenceChanged()
                        }
                    }

                    Text(
                        String(
                            format: String(localized: "meeting.calendar.recurrence.anchor"),
                            recurrenceAnchorName
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            Section {
                Picker(
                    String(localized: "meeting.calendar.field.alert"),
                    selection: $draft.leadTimeMinutes
                ) {
                    ForEach(alertOptions, id: \.minutes) { option in
                        Text(option.title).tag(option.minutes)
                            .disabled(!isAlertOptionAvailable(option.minutes))
                    }
                }
                .pickerStyle(.menu)
            }

            Section {
                TextField(
                    String(localized: "meeting.calendar.field.notes"),
                    text: $draft.notes,
                    axis: .vertical
                )
                .lineLimit(5...)
                .textInputAutocapitalization(.sentences)
                .focused($focusedField, equals: .notes)
            }
        }
        .scrollContentBackground(.hidden)
        .appCentered(
            maxWidth: AppPageWidth.content,
            iphoneMaxWidth: 760
        )
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemGroupedBackground))
        .environment(\.timeZone, displayTimezone)
        .onChange(of: draft.recurrenceFrequency) { _, frequency in
            if frequency != .none {
                normalizeRecurrenceEndDateIfNeeded()
            }
            onRecurrenceChanged()
        }
        .onChange(of: draft.hasRecurrenceEndDate) { _, isEnabled in
            if isEnabled {
                normalizeRecurrenceEndDateIfNeeded()
            }
            onRecurrenceChanged()
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                AppNavigationTextButton(title: String(localized: "common.done")) {
                    focusedField = nil
                }
            }
        }
    }

    private func isAlertOptionAvailable(_ minutes: Int?) -> Bool {
        guard let minutes else { return true }
        return MeetingReminderTiming.isAvailable(
            startDate: draft.startDate,
            durationMinutes: max(
                1,
                Int(draft.endDate.timeIntervalSince(draft.startDate) / 60)
            ),
            recurrence: draft.makeRecurrence(),
            leadTimeMinutes: minutes
        )
    }

    private var minimumRecurrenceEndDate: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = displayTimezone
        return calendar.startOfDay(for: draft.startDate)
    }

    private func normalizeRecurrenceEndDateIfNeeded() {
        guard draft.recurrenceEndDate < minimumRecurrenceEndDate else { return }
        draft.recurrenceEndDate = MeetingScheduleDraft.defaultRecurrenceEndDate(
            startDate: draft.startDate,
            timezoneId: draft.recurrenceAnchorTimezoneId
        )
    }

}

struct MeetingScheduleAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    var showsSettingsAction = false

    static var calendarFullAccessRequired: MeetingScheduleAlert {
        MeetingScheduleAlert(
            title: String(localized: "meeting.calendar.fullAccess.permission.title"),
            message: String(
                format: String(localized: "meeting.calendar.fullAccess.permission.message"),
                AppDisplay.name
            ),
            showsSettingsAction: true
        )
    }
}

private enum MeetingScheduleConflict {
    case inAppReminder(MeetingModel)
    case systemCalendar

    var alertMessage: String {
        switch self {
        case .inAppReminder:
            return String(localized: "meeting.add.conflict")
        case .systemCalendar:
            return String(localized: "meeting.add.conflict.systemCalendar")
        }
    }
}
