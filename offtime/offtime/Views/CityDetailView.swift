import SwiftUI

// MARK: - TimelineBar（详情页 48 个半小时色条）

struct TimelineBar: View {
    let hourlyHighlight: [Bool]
    let highlightColor: Color
    let nowHour: Double?

    var body: some View {
        VStack(spacing: 3) {
            Canvas { context, size in
                let segmentCount = max(hourlyHighlight.count, 1)
                let segW = size.width / CGFloat(segmentCount)
                let h = size.height
                for segment in 0..<segmentCount {
                    let x = CGFloat(segment) * segW
                    let rect = CGRect(x: x, y: 0, width: max(segW - 1, 1), height: h)
                    let color: Color = hourlyHighlight[segment] ? highlightColor : Color(.systemGray5)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
                }
                if let now = nowHour {
                    let nowX = CGFloat(now) / 24 * size.width
                    let marker = CGRect(x: nowX - 1, y: -2, width: 2, height: h + 4)
                    context.fill(Path(roundedRect: marker, cornerRadius: 1), with: .color(.red))
                }
            }
            .frame(height: 14)

            HStack {
                Text("0").font(.system(size: 9))
                Spacer()
                Text("6").font(.system(size: 9))
                Spacer()
                Text("12").font(.system(size: 9))
                Spacer()
                Text("18").font(.system(size: 9))
                Spacer()
                Text("24").font(.system(size: 9))
            }
            .foregroundColor(.secondary)
        }
    }
}

// MARK: - CityDetailView

private struct PendingReminder {
    let localMinuteOfDay: Int
    let targetMinuteOfDay: Int
}

struct CityDetailView: View {
    @EnvironmentObject private var appEnvironment: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: CityDetailViewModel
    @State private var processingReminderSlots: Set<Int> = []
    @State private var pendingReminder: PendingReminder?
    @State private var reminderToastMessage: String?
    @State private var isTargetWorkweekExpanded = false

    init(city: CityModel) {
        _viewModel = StateObject(wrappedValue: CityDetailViewModel(city: city))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                overlapCard
                workHoursCard
                myWorkHoursCard
                reminderCard
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(CityDisplay.primaryName(cityName: viewModel.city.cityName, cityEn: viewModel.city.cityEn))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .fontWeight(.semibold)
                }
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            viewModel.use24Hour = appEnvironment.settings.use24Hour
            viewModel.localTimezoneId = appEnvironment.settings.currentCityTimezoneId ?? TimeZone.current.identifier
            viewModel.localCityNameOverride = appEnvironment.settings.currentCityName
            viewModel.localCityEnOverride = appEnvironment.settings.currentCityEn
            applyLocalWorkSettings()
            Task {
                await viewModel.loadReminders()
            }
        }
        .onChange(of: appEnvironment.settings.currentCityTimezoneId) { _, _ in
            viewModel.localTimezoneId = appEnvironment.settings.currentCityTimezoneId ?? TimeZone.current.identifier
            viewModel.localCityNameOverride = appEnvironment.settings.currentCityName
            viewModel.localCityEnOverride = appEnvironment.settings.currentCityEn
            applyLocalWorkSettings()
        }
        .onChange(of: appEnvironment.settings.localWorkdayMask) { _, _ in
            applyLocalWorkSettings()
        }
        .onChange(of: appEnvironment.settings.localWorkHours) { _, _ in
            applyLocalWorkSettings()
        }
        .onReceive(appEnvironment.$currentDate) { newValue in
            viewModel.currentDate = newValue
        }
        .onDisappear {
            let targetWorkdaysChanged = viewModel.saveWorkHours()
            if targetWorkdaysChanged {
                Task {
                    let report = await viewModel.rescheduleRemindersAfterTargetWorkdayChange()
                    if report.hasFailures {
                        appEnvironment.reminderSyncMessage = String(
                            format: String(localized: "reminder.sync.failed"),
                            report.failures.count
                        )
                    }
                }
            }
            appEnvironment.citiesRevision += 1
        }
        .confirmationDialog(
            String(localized: "city.reminder.weekdays.prompt"),
            isPresented: Binding(
                get: { pendingReminder != nil },
                set: { if !$0 { pendingReminder = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(String(localized: "city.reminder.everyday")) {
                addPendingReminder(weekdayPolicy: .everyDay)
            }
            Button(String(localized: "city.reminder.weekdays.both")) {
                addPendingReminder(weekdayPolicy: .bothCities)
            }
            Button(
                String(
                    format: String(localized: "city.reminder.weekdays.single"),
                    localCityDisplayName
                )
            ) {
                addPendingReminder(weekdayPolicy: .currentCity)
            }
            Button(
                String(
                    format: String(localized: "city.reminder.weekdays.single"),
                    targetCityDisplayName
                )
            ) {
                addPendingReminder(weekdayPolicy: .targetCity)
            }
            Button(String(localized: "common.cancel"), role: .cancel) {
                pendingReminder = nil
            }
        }
        .toast(message: $reminderToastMessage)
    }

    private func applyLocalWorkSettings() {
        viewModel.updateLocalSchedule(
            hours: appEnvironment.settings.localWorkHours,
            workdays: appEnvironment.settings.localWorkdays
        )
    }

    private var localCityDisplayName: String {
        CityDisplay.primaryName(
            cityName: viewModel.localCityName,
            cityEn: viewModel.localCityEn
        )
    }

    private var targetCityDisplayName: String {
        CityDisplay.primaryName(
            cityName: viewModel.city.cityName,
            cityEn: viewModel.city.cityEn
        )
    }

    // MARK: - Target Contactable Hours

    private var workHoursCard: some View {
        detailCard {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(
                        format: String(localized: "detail.rules.title"),
                        targetCityDisplayName
                    ))
                    .font(.headline)
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                    Text(String(localized: "detail.rules.hint"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                dashedDivider()

                cityWorkHoursSection(
                    dstStatus: viewModel.targetDSTStatus,
                    countryCode: viewModel.targetCountryCode,
                    timezoneId: viewModel.city.timezoneId,
                    timeDifference: viewModel.timeDifference,
                    timeDifferenceColor: timeDifferenceColor,
                    timeText: viewModel.cityTime,
                    crossDay: viewModel.targetCrossDay,
                    hourlyHighlight: viewModel.targetHalfHourlyWorking,
                    highlightColor: viewModel.isTargetRestDay ? restDayTimelineHighlight : .blue,
                    nowHour: viewModel.targetNowHour,
                    workStartMinutes: $viewModel.targetWorkStartMinutes,
                    workEndMinutes: $viewModel.targetWorkEndMinutes,
                    workdays: $viewModel.targetWorkdays,
                    isRestDay: viewModel.isTargetRestDay,
                    isWorkweekExpanded: isTargetWorkweekExpanded,
                    onToggleWorkdays: toggleTargetWorkweekEditor
                )
            }
        }
    }

    // MARK: - My Contactable Hours

    private var myWorkHoursCard: some View {
        detailCard {
            localWorkHoursSummaryRow
        }
    }

    private var localWorkHoursSummaryRow: some View {
        NavigationLink {
            LocalWorkHoursSettingsView()
        } label: {
            ViewThatFits(in: .horizontal) {
                localWorkHoursSingleLineLayout
                localWorkHoursTwoLineLayout
            }
            .padding(.vertical, 4)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(String(localized: "detail.localWorkHours.editHint"))
    }

    private var localWorkHoursSingleLineLayout: some View {
        HStack(spacing: 4) {
            Text(localWorkHoursTitle)
                .font(.body)
                .fontWeight(.semibold)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 8)

            Text(localWorkHoursSummary)
                .font(.caption)
                .foregroundColor(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            localWorkHoursChevron
        }
    }

    private var localWorkHoursTwoLineLayout: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(localWorkHoursTitle)
                    .font(.body)
                    .fontWeight(.semibold)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 4) {
                Text(localWorkHoursSummary)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .trailing)

                localWorkHoursChevron
            }
        }
    }

    private var localWorkHoursTitle: String {
        String(
            format: String(localized: "detail.localWorkHours.title"),
            localCityDisplayName
        )
    }

    private var localWorkHoursChevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption2.weight(.bold))
            .foregroundColor(.secondary)
            .fixedSize()
    }

    private var localWorkHoursSummary: String {
        let settings = appEnvironment.settings
        return "\(settings.localWorkdays.summary) \(MinuteTime.text(settings.localWorkStartMinutes))–\(MinuteTime.text(settings.localWorkEndMinutes))"
    }

    private var timeDifferenceColor: Color {
        let offset = viewModel.timeDifference
        if offset == "0h" { return .secondary }
        return offset.hasPrefix("+") ? .green : .red
    }

    private var restDayBadgeBackground: Color {
        Color.orange.opacity(0.14)
    }

    private var restDayTimelineHighlight: Color {
        Color.blue.opacity(0.3)
    }

    private func cityWorkHoursSection(
        dstStatus: String?,
        countryCode: String,
        timezoneId: String,
        timeDifference: String,
        timeDifferenceColor: Color,
        timeText: String,
        crossDay: String?,
        hourlyHighlight: [Bool],
        highlightColor: Color,
        nowHour: Double?,
        workStartMinutes: Binding<Int>,
        workEndMinutes: Binding<Int>,
        workdays: Binding<Workweek>,
        isRestDay: Bool,
        isWorkweekExpanded: Bool,
        onToggleWorkdays: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                cityMetaRow(
                    countryCode: countryCode,
                    timezoneId: timezoneId,
                    timeDifference: timeDifference,
                    timeDifferenceColor: timeDifferenceColor,
                    dstStatus: dstStatus
                )
                Spacer(minLength: 0)
                HStack(alignment: .center, spacing: 4) {
                    if let crossDay {
                        CrossDayBadge(label: crossDay)
                    }
                    Text(String(localized: "detail.current.time.prefix"))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Text(timeText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                }
                .monospacedDigit()
                .lineLimit(1)
            }
            TimelineBar(
                hourlyHighlight: hourlyHighlight,
                highlightColor: highlightColor,
                nowHour: nowHour
            )
            workweekRow(
                workdays: workdays.wrappedValue,
                isRestDay: isRestDay,
                isExpanded: isWorkweekExpanded,
                onToggle: onToggleWorkdays
            )
            if isWorkweekExpanded {
                WorkweekInlineEditor(workweek: workdays)
                .padding(.top, 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            WorkHoursInlineEditor(
                startMinutes: workStartMinutes,
                endMinutes: workEndMinutes
            )
        }
    }

    private func workweekRow(
        workdays: Workweek,
        isRestDay: Bool,
        isExpanded: Bool,
        onToggle: @escaping () -> Void
    ) -> some View {
        Button(action: onToggle) {
            VStack(alignment: .trailing, spacing: 3) {
                HStack(alignment: .center, spacing: 6) {
                    Text(String(localized: "detail.workdays.title"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    if isRestDay {
                        Text(String(localized: "detail.workdays.restDay"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundColor(.orange)
                            .background(restDayBadgeBackground)
                            .clipShape(Capsule())
                    }
                    Spacer(minLength: 12)
                    HStack(spacing: 4) {
                        Text(String(localized: isExpanded
                            ? "detail.workdays.action.collapse"
                            : "detail.workdays.action.edit"))
                            .font(.caption.weight(.semibold))
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundColor(Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(.tertiarySystemFill))
                    .clipShape(Capsule())
                    .fixedSize(horizontal: true, vertical: false)
                }

                Text(workdays.summary)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(String(localized: isExpanded
            ? "detail.workdays.collapseHint"
            : "detail.workdays.expandHint"))
    }

    private func toggleTargetWorkweekEditor() {
        withAnimation(.easeInOut(duration: 0.2)) {
            isTargetWorkweekExpanded.toggle()
        }
    }

    // MARK: - Overlap

    private var overlapCard: some View {
        detailCard {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "detail.contactable.period"))
                        .font(.headline)
                        .foregroundColor(.primary)
                }
                dashedDivider()
                switch viewModel.availabilityState {
                case .noCommonWorkday:
                    unavailableScheduleContent(
                        title: "detail.contactable.noCommonWorkday.title",
                        detail: "detail.contactable.noCommonWorkday.detail"
                    )
                case .noCommonWorkingHours:
                    unavailableScheduleContent(
                        title: "detail.contactable.noCommonWorkingHours.title",
                        detail: "detail.contactable.noCommonWorkingHours.hint",
                        showsEditActions: false
                    )
                case .invalidSchedule:
                    unavailableScheduleContent(
                        title: "detail.contactable.invalid.title",
                        detail: "detail.contactable.invalid.detail"
                    )
                case .contactableNow, .todayRestDay, .nextAvailable, .noOverlap:
                    weeklyScheduleContent
                }
                if isContactStatusVisible {
                    contactStatusRow
                }
            }
        }
    }

    private var isContactStatusVisible: Bool {
        switch viewModel.availabilityState {
        case .contactableNow, .todayRestDay, .nextAvailable, .noOverlap:
            return true
        case .noCommonWorkday, .noCommonWorkingHours, .invalidSchedule:
            return false
        }
    }

    private var contactStatusRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: viewModel.overlap.isCurrentlyOverlapping ? "phone.fill" : "phone")
                .font(.footnote.weight(.semibold))

            Text(viewModel.overlapStatusText)
                .font(.footnote.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(viewModel.overlap.isCurrentlyOverlapping ? Color.green : Color.secondary)
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .combine)
    }

    private var weeklyScheduleContent: some View {
        let groups = viewModel.weeklyContactableScheduleGroups

        return VStack(spacing: 0) {
            ForEach(groups) { group in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(viewModel.weekdayLabel(for: group))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.green)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .frame(width: 104, alignment: .leading)

                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(group.ranges) { range in
                            Text(range.text)
                                .font(.body.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(Color.green)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)

                if group.id != groups.last?.id {
                    Rectangle()
                        .fill(Color.green.opacity(0.18))
                        .frame(height: 0.5)
                        .padding(.leading, 118)
                }
            }
        }
        .padding(.horizontal, 14)
        .background(Color.green.opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.green.opacity(0.16), lineWidth: 0.5)
        }
    }

    private func unavailableScheduleContent(
        title: LocalizedStringKey,
        detail: LocalizedStringKey?,
        showsEditActions: Bool = true
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "calendar.badge.exclamationmark")
                    .font(.headline)
                    .foregroundColor(.orange)
                    .frame(width: 28, height: 28)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            unavailableScheduleDetailRows

            if showsEditActions {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        scheduleEditActions
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        scheduleEditActions
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private var unavailableScheduleDetailRows: some View {
        switch viewModel.availabilityState {
        case .noCommonWorkday:
            VStack(alignment: .leading, spacing: 8) {
                comparisonRow(
                    label: "detail.contactable.yourDays",
                    value: viewModel.localWorkdays.summary
                )
                comparisonRow(
                    label: "detail.contactable.theirDays",
                    value: viewModel.targetWorkdays.summary
                )
            }
        default:
            EmptyView()
        }
    }

    private func comparisonRow(
        label: LocalizedStringKey,
        value: String
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 12)

            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var scheduleEditActions: some View {
        NavigationLink {
            LocalWorkHoursSettingsView()
        } label: {
            Text(String(localized: "detail.contactable.editLocal"))
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.borderless)

        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                isTargetWorkweekExpanded = true
            }
        } label: {
            Text(String(localized: "detail.contactable.editTarget"))
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.borderless)
    }

    // MARK: - City Reminder

    private var reminderCard: some View {
        detailCard {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "city.reminder.title"))
                        .font(.headline)
                        .foregroundColor(.primary)

                    Text(String(localized: "city.reminder.hint"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                dashedDivider()

                let reminderCreationUnavailable = viewModel.isReminderCreationUnavailable
                let contactableSlots = reminderCreationUnavailable
                    ? []
                    : viewModel.weeklyContactableSlots
                let unavailableReminders = reminderCreationUnavailable
                    ? viewModel.reminders
                    : viewModel.orphanedReminders

                if reminderCreationUnavailable {
                    reminderUnavailableContent
                }

                if !contactableSlots.isEmpty {
                    ForEach(contactableSlots) { slot in
                        ReminderRow(
                            targetMinuteOfDay: slot.targetMinuteOfDay,
                            localMinuteOfDay: slot.localMinuteOfDay,
                            cityName: targetCityDisplayName,
                            dayLabel: viewModel.targetDayLabel(for: slot.date),
                            existing: viewModel.reminder(atLocalMinute: slot.localMinuteOfDay),
                            isProcessing: processingReminderSlots.contains(slot.localMinuteOfDay),
                            onToggle: { existing in
                                Task {
                                    await toggleReminder(
                                        existing,
                                        localMinuteOfDay: slot.localMinuteOfDay,
                                        targetMinuteOfDay: slot.targetMinuteOfDay
                                    )
                                }
                            }
                        )
                        .equatable()
                    }
                } else if !reminderCreationUnavailable {
                    Text(String(localized: "city.reminder.empty"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 8)
                }

                if !unavailableReminders.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundColor(.orange)
                            Text(String(localized: reminderCreationUnavailable
                                ? "city.reminder.existing.unavailable"
                                : "city.reminder.outdated"))
                                .font(.caption2)
                                .foregroundColor(.orange)
                        }
                        ForEach(unavailableReminders) { reminder in
                            OrphanedReminderRow(
                                reminder: reminder,
                                cityName: targetCityDisplayName,
                                removalAccessibilityLabel: String(localized: reminderCreationUnavailable
                                    ? "city.reminder.remove.blocked"
                                    : "city.reminder.remove.outdated"),
                                isProcessing: processingReminderSlots.contains(
                                    reminder.hour * MinuteTime.minutesPerHour + reminder.minute
                                )
                            ) {
                                removeReminder(reminder)
                            }
                        }
                    }
                    .padding(.top, 4)
                }

                if let status = viewModel.reminderStatus {
                    Text(status)
                        .font(.caption)
                        .foregroundColor(viewModel.reminderStatusIsError ? .red : .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func removeReminder(_ reminder: CityReminderGroup) {
        let slotID = reminder.hour * MinuteTime.minutesPerHour + reminder.minute
        guard !processingReminderSlots.contains(slotID) else { return }
        processingReminderSlots.insert(slotID)
        Task { @MainActor in
            await viewModel.removeReminder(reminder)
            processingReminderSlots.remove(slotID)
        }
    }

    private var reminderUnavailableContent: some View {
        let detailKey: LocalizedStringKey = switch viewModel.availabilityState {
        case .noCommonWorkday:
            "city.reminder.noCommonWorkday.detail"
        case .noCommonWorkingHours:
            "city.reminder.noCommonWorkingHours.detail"
        default:
            "city.reminder.empty"
        }

        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.caption)
                .foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "city.reminder.unavailable.title"))
                    .font(.caption.weight(.semibold))
                Text(detailKey)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func toggleReminder(
        _ existing: CityReminderGroup?,
        localMinuteOfDay: Int,
        targetMinuteOfDay: Int
    ) async {
        if let existing {
            guard !processingReminderSlots.contains(localMinuteOfDay) else { return }
            processingReminderSlots.insert(localMinuteOfDay)
            defer { processingReminderSlots.remove(localMinuteOfDay) }
            await viewModel.removeReminder(existing)
        } else {
            pendingReminder = PendingReminder(
                localMinuteOfDay: localMinuteOfDay,
                targetMinuteOfDay: targetMinuteOfDay
            )
        }
    }

    private func addPendingReminder(weekdayPolicy: CityReminderWeekdayPolicy) {
        guard let pendingReminder else { return }
        self.pendingReminder = nil
        let slotID = pendingReminder.localMinuteOfDay
        guard !processingReminderSlots.contains(slotID) else { return }
        processingReminderSlots.insert(slotID)
        Task { @MainActor in
            let added = await viewModel.addContactableReminder(
                localMinuteOfDay: pendingReminder.localMinuteOfDay,
                targetMinuteOfDay: pendingReminder.targetMinuteOfDay,
                weekdayPolicy: weekdayPolicy
            )
            processingReminderSlots.remove(slotID)
            if added {
                reminderToastMessage = String(localized: "city.reminder.added.success")
            }
        }
    }

    // MARK: - Components

    private func cardHeader(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        @ViewBuilder accessory: () -> some View = { EmptyView() }
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundColor(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                accessory()
            }
        }
    }

    private func dashedDivider() -> some View {
        GeometryReader { proxy in
            Path { path in
                path.move(to: CGPoint(x: 0, y: proxy.size.height / 2))
                path.addLine(to: CGPoint(x: proxy.size.width, y: proxy.size.height / 2))
            }
            .stroke(
                Color(.separator).opacity(0.55),
                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
            )
        }
        .frame(height: 1)
    }

    /// 城市元信息行：国旗 国家名 · UTC · 时差（与时钟列表卡片一致）
    private func cityMetaRow(
        countryCode: String,
        timezoneId: String,
        timeDifference: String,
        timeDifferenceColor: Color,
        dstStatus: String?
    ) -> some View {
        HStack(spacing: 6) {
            if !countryCode.isEmpty {
                Text(flagEmoji(for: countryCode))
                    .font(.system(size: 13))
                Text(appCountryName(for: countryCode))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Text("·")
                .font(.caption2)
                .foregroundColor(Color(.tertiaryLabel))
            Text(utcText(for: timezoneId))
                .font(.caption2)
                .foregroundColor(.secondary)
                .monospacedDigit()
            Text("·")
                .font(.caption2)
                .foregroundColor(Color(.tertiaryLabel))
            Text(String(localized: "clock.time.difference"))
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(timeDifference)
                .font(.caption.weight(.semibold))
                .foregroundColor(timeDifferenceColor)
                .monospacedDigit()
            dstBadge(dstStatus)
        }
        .lineLimit(1)
    }

    /// 夏令时胶囊标签
    @ViewBuilder
    private func dstBadge(_ status: String?) -> some View {
        if let status {
            Text(status)
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .background(Color.blue.opacity(0.15))
                .foregroundColor(.blue)
                .cornerRadius(3)
        }
    }

    private func detailCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground))
            .cornerRadius(16)
            .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 2)
    }
}

// MARK: - Reminder Row

private struct ReminderRow: View, Equatable {
    let targetMinuteOfDay: Int
    let localMinuteOfDay: Int
    let cityName: String
    let dayLabel: String?
    let existing: CityReminderGroup?
    let isProcessing: Bool
    let onToggle: (CityReminderGroup?) -> Void

    static func == (lhs: ReminderRow, rhs: ReminderRow) -> Bool {
        lhs.targetMinuteOfDay == rhs.targetMinuteOfDay
            && lhs.localMinuteOfDay == rhs.localMinuteOfDay
            && lhs.cityName == rhs.cityName
            && lhs.dayLabel == rhs.dayLabel
            && lhs.existing == rhs.existing
            && lhs.isProcessing == rhs.isProcessing
    }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Text(MinuteTime.text(localMinuteOfDay))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                HStack(spacing: 3) {
                    Text("(")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(cityName)
                        .font(.caption)
                        .foregroundColor(.secondary)
                    if let dayLabel {
                        Text(dayLabel)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Text(MinuteTime.text(targetMinuteOfDay))
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                    Text(")")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer(minLength: 0)

            if existing == nil {
                Button {
                    onToggle(existing)
                } label: {
                    Text(String(localized: "city.reminder.add"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.accentColor)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isProcessing)
            } else {
                Button {
                    onToggle(existing)
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundColor(.green)
                }
                .buttonStyle(.plain)
                .disabled(isProcessing)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(.tertiarySystemFill))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityLabel(existing == nil
            ? String(localized: "city.reminder.add")
            : String(localized: "city.reminder.cancel")
        )
    }
}

// MARK: - Orphaned Reminder Row

private struct OrphanedReminderRow: View {
    let reminder: CityReminderGroup
    let cityName: String
    let removalAccessibilityLabel: String
    let isProcessing: Bool
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Text(
                    MinuteTime.text(
                        reminder.hour * MinuteTime.minutesPerHour + reminder.minute
                    )
                )
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
                HStack(spacing: 3) {
                    Text("(")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(cityName)
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(
                        MinuteTime.text(
                            reminder.targetHour * MinuteTime.minutesPerHour + reminder.targetMinute
                        )
                    )
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                    Text(")")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            Button {
                onRemove()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundColor(.orange)
            }
            .buttonStyle(.plain)
            .disabled(isProcessing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityLabel(removalAccessibilityLabel)
    }
}

// MARK: - 城市元信息辅助

/// 国家码 → 国旗 Emoji；非法/空返回 🌐 占位
private func flagEmoji(for countryCode: String) -> String {
    let upper = countryCode.uppercased()
    guard upper.count == 2, upper.allSatisfy({ $0.isASCII && $0.isLetter }) else {
        return "🌐"
    }
    let base: UInt32 = 127397
    return upper.unicodeScalars
        .compactMap { UnicodeScalar(base + $0.value) }
        .reduce(into: "") { result, scalar in
            result.unicodeScalars.append(scalar)
        }
}

/// 当前 App 语言下的国家名
private func appCountryName(for countryCode: String) -> String {
    guard countryCode.count == 2 else { return "" }
    let language = Bundle.main.preferredLocalizations.first ?? "zh-Hans"
    let locale: Locale
    switch language {
    case "en": locale = Locale(identifier: "en_US")
    default: locale = Locale(identifier: "zh_CN")
    }
    return locale.localizedString(forRegionCode: countryCode) ?? ""
}

/// 时区 ID → UTC 偏移文案，如 UTC+8
private func utcText(for timezoneId: String) -> String {
    guard let timeZone = TimeZone(identifier: timezoneId) else { return "" }
    let seconds = timeZone.secondsFromGMT()
    let hours = seconds / 3600
    let minutes = abs(seconds % 3600) / 60
    if minutes == 0 {
        return String(format: "UTC%+d", hours)
    }
    return String(format: "UTC%+d:%02d", hours, minutes)
}
