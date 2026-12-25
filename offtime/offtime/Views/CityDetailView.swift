import SwiftUI

// MARK: - CityDetailView

struct CityDetailView: View {
    @EnvironmentObject private var appEnvironment: AppEnvironment
    @EnvironmentObject private var cityDataCoordinator: CityDataCoordinator
    @EnvironmentObject private var actionSheetPresenter: AppActionSheetPresenter
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: CityDetailViewModel
    @State private var processingReminderSlots: Set<Int> = []
    @State private var reminderToastMessage: String?
    @State private var isTargetWorkweekExpanded = false
    @State private var isShowingCustomNameEditor = false
    @State private var customNameDraft = ""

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
            .padding(.vertical, 16)
            .appCentered(
                maxWidth: AppPageWidth.content,
                iphoneMaxWidth: 760,
                horizontalPadding: 16
            )
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(viewModel.displayName)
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
            AppToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(viewModel.displayName)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let customNameCitySubtitle {
                        Text(customNameCitySubtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            AppToolbarItem(placement: .navigationBarTrailing) {
                AppNavigationIconButton(
                    systemImage: "square.and.pencil",
                    accessibilityLabel: String(localized: "city.customName.edit")
                ) {
                    presentCustomNameEditor()
                }
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            viewModel.use24Hour = appEnvironment.settings.use24Hour
            applyCurrentLocation()
            applyLocalWorkSettings()
            Task {
                await viewModel.loadReminders()
            }
        }
        .onChange(of: appEnvironment.settings.currentLocation) { _, _ in
            applyCurrentLocation()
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
            Task {
                let targetWorkdaysChanged = await viewModel.saveWorkHours(
                    using: cityDataCoordinator
                )
                if targetWorkdaysChanged {
                    let report = await viewModel.rescheduleRemindersAfterTargetWorkdayChange()
                    if report.hasFailures {
                        appEnvironment.reminderSyncMessage = LocalizedCountText.message(
                            singularKey: "reminder.sync.failed.one",
                            pluralKey: "reminder.sync.failed.many",
                            count: report.failures.count
                        )
                    }
                }
            }
        }
        .toast(message: $reminderToastMessage)
        .sheet(
            isPresented: $isShowingCustomNameEditor
        ) {
            CityCustomNameEditorView(
                text: $customNameDraft,
                title: String(localized: "city.customName.edit"),
                cityDisplayName: CityDisplay.primaryName(
                    cityName: viewModel.city.cityName,
                    cityEn: viewModel.city.cityEn
                ),
                originalText: viewModel.customName,
                onClear: clearCustomNameAction,
                onCancel: {
                    isShowingCustomNameEditor = false
                },
                onSave: {
                    saveCustomName(customNameDraft)
                }
            )
        }
    }

    private func applyLocalWorkSettings() {
        viewModel.updateLocalSchedule(
            hours: appEnvironment.settings.localWorkHours,
            workdays: appEnvironment.settings.localWorkdays
        )
    }

    private func applyCurrentLocation() {
        let location = appEnvironment.settings.currentLocation
        viewModel.localTimezoneId = location.timezoneId
        viewModel.localCityNameOverride = location.cityNames?.name
        viewModel.localCityEnOverride = location.cityNames?.en
    }

    private var localCityDisplayName: String {
        CityDisplay.primaryName(
            cityName: viewModel.localCityName,
            cityEn: viewModel.localCityEn
        )
    }

    private var targetCityDisplayName: String {
        viewModel.displayName
    }

    private var customNameCitySubtitle: String? {
        guard CityDisplay.normalizedCustomName(viewModel.customName) != nil else {
            return nil
        }
        return CityDisplay.secondaryName(
            cityName: viewModel.city.cityName,
            cityEn: viewModel.city.cityEn,
            customName: viewModel.customName
        )
    }

    private var clearCustomNameAction: (() -> Void)? {
        guard CityDisplay.normalizedCustomName(viewModel.customName) != nil else {
            return nil
        }
        return { saveCustomName(nil) }
    }

    private func presentCustomNameEditor() {
        customNameDraft = viewModel.customName ?? ""
        isShowingCustomNameEditor = true
    }

    private func saveCustomName(_ value: String?) {
        let normalizedValue = CityDisplay.normalizedCustomName(value)
        let currentValue = CityDisplay.normalizedCustomName(viewModel.customName)
        guard normalizedValue != currentValue else {
            isShowingCustomNameEditor = false
            return
        }

        isShowingCustomNameEditor = false
        Task { @MainActor in
            let saved = await viewModel.updateCustomName(
                value,
                using: cityDataCoordinator
            )
            reminderToastMessage = String(
                localized: saved
                    ? "city.customName.saved"
                    : "city.customName.save.failed"
            )
        }
    }

    // MARK: - Target Contactable Hours

    private var workHoursCard: some View {
        detailCard {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(
                        format: String(localized: "detail.rules.title"),
                        targetCityDisplayName
                    ))
                    .font(.headline)
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                    targetCityMetaHeader
                }

                dashedDivider()

                cityWorkHoursSection(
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
        String(localized: "detail.localWorkHours.title")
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

    private var targetCityMetaHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            cityMetaRow(
                countryCode: viewModel.targetCountryCode,
                timeDifference: viewModel.timeDifference,
                timeDifferenceColor: timeDifferenceColor,
                dstStatus: viewModel.targetDSTStatus
            )

            Spacer(minLength: 12)
            currentTimeMeta(
                crossDay: viewModel.targetCrossDay,
                timeText: viewModel.cityTime
            )
        }
    }

    private func cityWorkHoursSection(
        workStartMinutes: Binding<Int>,
        workEndMinutes: Binding<Int>,
        workdays: Binding<Workweek>,
        isRestDay: Bool,
        isWorkweekExpanded: Bool,
        onToggleWorkdays: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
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
                VStack(spacing: 4) {
                    ForEach(group.ranges) { range in
                        weeklyScheduleRow(
                            group: group,
                            range: range,
                            showsWeekday: range.id == group.ranges.first?.id
                        )
                    }
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)

                if group.id != groups.last?.id {
                    Rectangle()
                        .fill(Color(uiColor: .separator).opacity(0.4))
                        .frame(height: 0.5)
                }
            }
        }
        .padding(.horizontal, 14)
        .background(Color.accentColor.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.14), lineWidth: 0.5)
        }
    }

    private func weeklyScheduleRow(
        group: WeeklyContactableScheduleGroup,
        range: ContactableTimeRange,
        showsWeekday: Bool
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group {
                if showsWeekday {
                    Text(viewModel.weekdayLabel(for: group))
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(verbatim: "")
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            timeRangeText(range)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .center)

            durationText(range, allowsWrapping: false)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func timeRangeText(_ range: ContactableTimeRange) -> some View {
        Text(range.text)
            .font(.body.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(Color.accentColor)
    }

    private func durationText(
        _ range: ContactableTimeRange,
        allowsWrapping: Bool
    ) -> some View {
        let text = range.durationText()
        return Text(text)
            .font(.subheadline.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(Color(.systemIndigo))
            .lineLimit(allowsWrapping ? nil : 1)
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: !allowsWrapping, vertical: true)
            .accessibilityLabel(text)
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
                            policyText: viewModel.reminder(atLocalMinute: slot.localMinuteOfDay).map {
                                reminderPolicyText($0.weekdayPolicy, for: $0)
                            },
                            isProcessing: processingReminderSlots.contains(slot.localMinuteOfDay),
                            onToggle: { existing in
                                Task {
                                    await toggleReminder(
                                        existing,
                                        localMinuteOfDay: slot.localMinuteOfDay,
                                        targetMinuteOfDay: slot.targetMinuteOfDay
                                    )
                                }
                            },
                            onEditPolicy: { reminder in
                                presentReminderPolicyActionSheet(for: reminder)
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
            guard !processingReminderSlots.contains(localMinuteOfDay) else { return }
            processingReminderSlots.insert(localMinuteOfDay)
            let added = await viewModel.addContactableReminder(
                localMinuteOfDay: localMinuteOfDay,
                targetMinuteOfDay: targetMinuteOfDay,
                weekdayPolicy: .bothCities
            )
            processingReminderSlots.remove(localMinuteOfDay)
            if added {
                reminderToastMessage = String(localized: "city.reminder.added.success")
            }
        }
    }

    private func updateReminderPolicy(
        _ reminder: CityReminderGroup,
        to policy: CityReminderWeekdayPolicy
    ) {
        let slotID = reminder.hour * MinuteTime.minutesPerHour + reminder.minute
        guard !processingReminderSlots.contains(slotID) else { return }
        processingReminderSlots.insert(slotID)
        Task { @MainActor in
            await viewModel.updateReminderPolicy(reminder, to: policy)
            processingReminderSlots.remove(slotID)
        }
    }

    private func presentReminderPolicyActionSheet(for reminder: CityReminderGroup) {
        actionSheetPresenter.present(
            AppActionSheetConfiguration(
                title: String(localized: "city.reminder.weekdays.prompt"),
                actions: CityReminderWeekdayPolicy.allCases.map { policy in
                    AppActionSheetAction(title: reminderPolicyText(policy, for: reminder)) {
                        updateReminderPolicy(reminder, to: policy)
                    }
                },
                cancelTitle: String(localized: "common.cancel")
            )
        )
    }

    private func reminderPolicyText(
        _ policy: CityReminderWeekdayPolicy,
        for reminder: CityReminderGroup
    ) -> String {
        switch policy {
        case .bothCities:
            return String(localized: "city.reminder.weekdays.both")
        case .everyDay:
            return String(localized: "city.reminder.everyday")
        case .currentCity:
            return String(
                format: String(localized: "city.reminder.weekdays.single"),
                localCityDisplayName
            )
        case .targetCity:
            return String(
                format: String(localized: "city.reminder.weekdays.single"),
                CityDisplay.primaryName(
                    cityName: reminder.cityName,
                    cityEn: viewModel.city.cityEn,
                    customName: viewModel.customName
                )
            )
        }
    }

    // MARK: - Components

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

    /// 城市元信息行：国旗、国家名、时差与夏令时状态。
    private func cityMetaRow(
        countryCode: String,
        timeDifference: String,
        timeDifferenceColor: Color,
        dstStatus: String?
    ) -> some View {
        HStack(alignment: .center, spacing: 6) {
            cityIdentityMeta(countryCode: countryCode)
            Text("·")
                .font(.caption2)
                .foregroundColor(Color(.tertiaryLabel))
                .fixedSize()
            cityTimeDifferenceMeta(
                timeDifference: timeDifference,
                timeDifferenceColor: timeDifferenceColor,
                dstStatus: dstStatus
            )
        }
    }

    private func cityIdentityMeta(countryCode: String) -> some View {
        HStack(alignment: .center, spacing: 6) {
            if !countryCode.isEmpty {
                Text(flagEmoji(for: countryCode))
                    .font(.system(size: 13))
                    .fixedSize()
                Text(appCountryName(for: countryCode))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func cityTimeDifferenceMeta(
        timeDifference: String,
        timeDifferenceColor: Color,
        dstStatus: String?
    ) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(String(localized: "clock.time.difference"))
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(timeDifference)
                .font(.caption.weight(.semibold))
                .foregroundColor(timeDifferenceColor)
                .monospacedDigit()
            dstBadge(dstStatus)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func currentTimeMeta(crossDay: String?, timeText: String) -> some View {
        HStack(alignment: .center, spacing: 4) {
            Text(String(localized: "detail.current.time.prefix"))
                .font(.subheadline)
                .foregroundColor(.secondary)
            if let crossDay {
                CrossDayBadge(label: crossDay)
            }
            Text(timeText)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.primary)
        }
        .monospacedDigit()
        .fixedSize(horizontal: true, vertical: false)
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
    let policyText: String?
    let isProcessing: Bool
    let onToggle: (CityReminderGroup?) -> Void
    let onEditPolicy: (CityReminderGroup) -> Void

    static func == (lhs: ReminderRow, rhs: ReminderRow) -> Bool {
        lhs.targetMinuteOfDay == rhs.targetMinuteOfDay
            && lhs.localMinuteOfDay == rhs.localMinuteOfDay
            && lhs.cityName == rhs.cityName
            && lhs.dayLabel == rhs.dayLabel
            && lhs.existing == rhs.existing
            && lhs.policyText == rhs.policyText
            && lhs.isProcessing == rhs.isProcessing
    }

    var body: some View {
        HStack(spacing: 12) {
            if let existing {
                Button {
                    onEditPolicy(existing)
                } label: {
                    reminderSummary
                }
                .buttonStyle(.plain)
                .disabled(isProcessing)
                .accessibilityLabel(String(
                    format: String(localized: "city.reminder.changePolicy"),
                    policyText ?? ""
                ))
                .accessibilityHint(String(localized: "city.reminder.editPolicyHint"))
            } else {
                reminderSummary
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
                .accessibilityLabel(String(localized: "city.reminder.add"))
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
                .accessibilityLabel(String(localized: "city.reminder.remove"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(.tertiarySystemFill))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var reminderSummary: some View {
        VStack(alignment: .leading, spacing: 5) {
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

            if let policyText {
                HStack(spacing: 4) {
                    Image(systemName: "repeat")
                    Text(policyText)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                }
                .font(.caption2)
                .foregroundColor(.secondary)
            }
        }
        .contentShape(Rectangle())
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
    return AppLocalization.locale.localizedString(forRegionCode: countryCode) ?? ""
}
