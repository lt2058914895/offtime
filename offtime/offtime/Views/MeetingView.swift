import SwiftUI
import SwiftData
import EventKit
import UIKit

/// 跨时区多城联系：勾选城市 + 设置时长与日期 → 生成共同可联系时间 → 可选分享或安排会议。
struct MeetingView: View {
    @StateObject private var viewModel = MeetingViewModel()
    @StateObject private var avoidanceController = MeetingAvoidanceViewModel()
    @Query private var meetingRecords: [MeetingModel]
    @EnvironmentObject private var appEnvironment: AppEnvironment
    @EnvironmentObject private var cityDataCoordinator: CityDataCoordinator
    @EnvironmentObject private var participantGroupCoordinator:
        MeetingParticipantGroupCoordinator
    @EnvironmentObject private var proAccessService: ProAccessService
    @EnvironmentObject private var avoidanceService: MeetingAvoidanceService
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @State private var lastSeenCitiesRevision: Int = 0
    @State private var selectedWindow: MeetingAvailabilityWindow?
    @State private var toastMessage: String?
    @State private var showMeetingRecords = false
    @State private var isShowingParticipantGroups = false
    @State private var highlightedMeetingID: UUID?
    @State private var isAppeared = false
    @State private var inAppBusyIntervals: [MeetingBusyInterval] = []
    @State private var systemCalendarBusyIntervals: [MeetingBusyInterval] = []
    @State private var inAppBusyRefreshRevision: UInt64 = 0
    @State private var systemCalendarRefreshRevision: UInt64 = 0
    @State private var systemCalendarRefreshTask: Task<Void, Never>?
    @ObservedObject private var notificationNavigation = NotificationNavigationCenter.shared
    var embedsNavigationStack: Bool = true
    var isTabRoot: Bool = false
    private let tabSelection: Binding<AppTab>?

    private let timezoneService = TimezoneService.shared

    init(
        embedsNavigationStack: Bool = true,
        isTabRoot: Bool = false,
        tabSelection: Binding<AppTab>? = nil
    ) {
        self.embedsNavigationStack = embedsNavigationStack
        self.isTabRoot = isTabRoot
        self.tabSelection = tabSelection
    }

    private var use24Hour: Bool {
        appEnvironment.settings.use24Hour
    }

    private var isAvoidExistingSchedulesEnabled: Bool {
        avoidanceService.isEffectivelyEnabled(
            isProUnlocked: proAccessService.isUnlocked
        )
    }

    private var tabBarVisibility: Visibility {
        guard isTabRoot else { return .hidden }
        return showMeetingRecords ? .hidden : .visible
    }

    /// 页面可见且 App 在前台时刷新分钟级时间。
    private var shouldRunTimer: Bool {
        scenePhase == .active && isAppeared && isSelectedTabRoot
    }

    private var isSelectedTabRoot: Bool {
        guard isTabRoot else { return true }
        return tabSelection?.wrappedValue == .meeting
    }

    private func updateTimer() {
        if shouldRunTimer {
            appEnvironment.startMinuteClock()
        } else {
            appEnvironment.stopMinuteClock()
        }
    }

    private func loadParticipants() async {
        await cityDataCoordinator.loadIfNeeded()
        let currentLocation = appEnvironment.settings.currentLocation
        let localTimezoneId = currentLocation.timezoneId
        let currentCityNames = currentLocation.cityNames
        await viewModel.loadParticipants(
            localTimezoneId: localTimezoneId,
            localCityName: currentCityNames?.name,
            localCityEn: currentCityNames?.en,
            localWorkHours: appEnvironment.settings.localWorkHours,
            localWorkdays: appEnvironment.settings.localWorkdays,
            cities: cityDataCoordinator.cities
        )
        do {
            try await participantGroupCoordinator.loadIfNeeded()
            viewModel.reconcileAppliedGroup(
                with: participantGroupCoordinator.groups
            )
        } catch {
            // 组合不可用不应阻塞多城联系的核心计算。
        }
        lastSeenCitiesRevision = appEnvironment.citiesRevision
        syncBusyIntervalsToViewModel()
    }

    private var avoidExistingSchedulesBinding: Binding<Bool> {
        Binding(
            get: { isAvoidExistingSchedulesEnabled },
            set: { isEnabled in
                avoidanceController.setEnabled(
                    isEnabled,
                    isProUnlocked: proAccessService.isUnlocked
                )
            }
        )
    }

    private nonisolated struct SystemCalendarRefreshIdentity: Hashable, Sendable {
        let isActive: Bool
        let isEnabled: Bool
        let timezoneId: String
        let localDay: Date
    }

    private nonisolated struct InAppBusyRefreshIdentity: Hashable, Sendable {
        let isActive: Bool
        let isEnabled: Bool
        let timezoneId: String
        let localDay: Date
        let sources: [MeetingBusyScheduleSource]
    }

    private var inAppBusyScheduleSources: [MeetingBusyScheduleSource] {
        meetingRecords.compactMap { meeting in
            guard meeting.scheduleSource == .inAppReminder,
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
        .sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private var inAppBusyRefreshIdentity: InAppBusyRefreshIdentity {
        var calendar = Calendar(identifier: .gregorian)
        let timezone = TimeZone(identifier: viewModel.localTimezoneId) ?? .current
        calendar.timeZone = timezone
        return InAppBusyRefreshIdentity(
            isActive: shouldRunTimer,
            isEnabled: isAvoidExistingSchedulesEnabled,
            timezoneId: timezone.identifier,
            localDay: calendar.startOfDay(for: viewModel.currentDate),
            sources: inAppBusyScheduleSources
        )
    }

    private var systemCalendarRefreshIdentity: SystemCalendarRefreshIdentity {
        var calendar = Calendar(identifier: .gregorian)
        let timezone = TimeZone(identifier: viewModel.localTimezoneId) ?? .current
        calendar.timeZone = timezone
        return SystemCalendarRefreshIdentity(
            isActive: shouldRunTimer,
            isEnabled: isAvoidExistingSchedulesEnabled,
            timezoneId: timezone.identifier,
            localDay: calendar.startOfDay(for: viewModel.currentDate)
        )
    }

    private func inAppBusyQueryRange() -> (start: Date, end: Date)? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: viewModel.localTimezoneId) ?? .current
        let today = calendar.startOfDay(for: viewModel.currentDate)
        guard let horizonEnd = calendar.date(byAdding: .day, value: 14, to: today) else {
            return nil
        }
        return (today, horizonEnd)
    }

    @MainActor
    private func refreshInAppBusyIntervals() async {
        inAppBusyRefreshRevision &+= 1
        let revision = inAppBusyRefreshRevision

        guard isAvoidExistingSchedulesEnabled else {
            inAppBusyIntervals = []
            syncBusyIntervalsToViewModel()
            return
        }
        guard shouldRunTimer,
              let range = inAppBusyQueryRange() else {
            return
        }

        let identity = inAppBusyRefreshIdentity
        let startDate = range.start
        let endDate = range.end
        let intervals = await Task.detached(priority: .userInitiated) {
            MeetingBusyIntervalCalculator.intervals(
                for: identity.sources,
                from: startDate,
                to: endDate
            )
        }.value

        guard !Task.isCancelled,
              shouldRunTimer,
              revision == inAppBusyRefreshRevision else {
            return
        }
        inAppBusyIntervals = intervals
        syncBusyIntervalsToViewModel()
    }

    private func syncBusyIntervalsToViewModel() {
        guard isAvoidExistingSchedulesEnabled else {
            viewModel.busyIntervals = []
            return
        }
        viewModel.busyIntervals = (inAppBusyIntervals + systemCalendarBusyIntervals)
            .sorted {
                if $0.startDate != $1.startDate {
                    return $0.startDate < $1.startDate
                }
                if $0.endDate != $1.endDate {
                    return $0.endDate < $1.endDate
                }
                return $0.id < $1.id
            }
    }

    private func systemCalendarQueryRange() -> (start: Date, end: Date)? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: viewModel.localTimezoneId) ?? .current
        let today = calendar.startOfDay(for: viewModel.currentDate)
        guard let end = calendar.date(byAdding: .day, value: 14, to: today),
              let start = calendar.date(byAdding: .day, value: -1, to: today) else {
            return nil
        }
        return (start, end)
    }

    @MainActor
    private func refreshSystemCalendarBusyIntervals(refreshing: Bool = false) async {
        systemCalendarRefreshTask?.cancel()
        systemCalendarRefreshRevision &+= 1
        let revision = systemCalendarRefreshRevision
        await loadSystemCalendarBusyIntervals(
            refreshing: refreshing,
            revision: revision
        )
    }

    @MainActor
    private func loadSystemCalendarBusyIntervals(
        refreshing: Bool,
        revision: UInt64
    ) async {
        guard revision == systemCalendarRefreshRevision else { return }

        guard isAvoidExistingSchedulesEnabled else {
            systemCalendarBusyIntervals = []
            syncBusyIntervalsToViewModel()
            return
        }
        guard shouldRunTimer else { return }

        let service = MeetingCalendarService.shared
        guard avoidanceController.revalidateCalendarAccess(
            isProUnlocked: proAccessService.isUnlocked
        ) else {
            systemCalendarBusyIntervals = []
            syncBusyIntervalsToViewModel()
            return
        }
        guard let range = systemCalendarQueryRange() else {
            systemCalendarBusyIntervals = []
            syncBusyIntervalsToViewModel()
            return
        }

        let intervals: [MeetingBusyInterval]
        if refreshing {
            intervals = await service.refreshBusyIntervals(
                from: range.start,
                to: range.end
            )
        } else {
            intervals = await service.busyIntervals(
                from: range.start,
                to: range.end
            )
        }
        guard !Task.isCancelled,
              shouldRunTimer,
              revision == systemCalendarRefreshRevision else {
            return
        }
        systemCalendarBusyIntervals = intervals
        syncBusyIntervalsToViewModel()
    }

    private func scheduleSystemCalendarChangeRefresh() {
        cancelSystemCalendarRefresh()
        let revision = systemCalendarRefreshRevision
        let service = MeetingCalendarService.shared

        systemCalendarRefreshTask = Task { @MainActor in
            await service.invalidateBusyIntervalCache()
            guard shouldRunTimer, isAvoidExistingSchedulesEnabled else {
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }
            guard !Task.isCancelled, revision == systemCalendarRefreshRevision else {
                return
            }
            await loadSystemCalendarBusyIntervals(
                refreshing: true,
                revision: revision
            )
        }
    }

    private func cancelSystemCalendarRefresh() {
        systemCalendarRefreshTask?.cancel()
        systemCalendarRefreshTask = nil
        systemCalendarRefreshRevision &+= 1
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
            return
        }
        UIApplication.shared.open(url)
    }

    private func routeMeetingNotificationIfNeeded() {
        guard let meetingID = notificationNavigation.pendingMeetingID else { return }
        highlightedMeetingID = meetingID
        showMeetingRecords = true
        notificationNavigation.clearMeeting()
    }

    private var meetingContent: some View {
        AppAdaptiveWidth { widthClass in
            meetingPage(
                layout: MeetingDateWindowLayout(
                    widthClass: widthClass,
                    usesTabletLayout: AppDeviceLayout.usesTabletLayout
                )
            )
        }
    }

    private func meetingPage(layout: MeetingDateWindowLayout) -> some View {
        let content = meetingPageContent(layout: layout)
        let page = meetingPageNavigationChrome(content)
        let lifecycleAwarePage = meetingPageLifecycleObservers(page)
        let participantAwarePage = meetingPageParticipantObservers(lifecycleAwarePage)
        let calendarAwarePage = meetingPageCalendarObservers(participantAwarePage)
        return meetingPagePresentation(calendarAwarePage)
    }

    private func meetingPageContent(layout: MeetingDateWindowLayout) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                participantOverlapCard
                settingsCard(layout: layout)
                windowsCard
            }
            .padding(.vertical, 16)
            .appCentered(
                maxWidth: AppPageWidth.content,
                iphoneMaxWidth: 792,
                horizontalPadding: 16
            )
        }
        .background(Color(.systemGroupedBackground))
    }

    private func meetingPageNavigationChrome<Content: View>(_ content: Content) -> some View {
        content
        .navigationTitle(String(localized: "settings.meeting.recommendation.title"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar(tabBarVisibility, for: .tabBar)
        .toolbar {
            if !isTabRoot {
                AppToolbarItem(placement: .navigationBarLeading) {
                    AppNavigationIconButton(
                        systemImage: "chevron.left",
                        accessibilityLabel: String(localized: "common.back"),
                        action: { dismiss() }
                    )
                }
            }
            AppToolbarItem(placement: .navigationBarTrailing) {
                AppNavigationTextButton(title: String(localized: "meeting.recommendation.records")) {
                    highlightedMeetingID = nil
                    showMeetingRecords = true
                }
            }
        }
    }

    private func meetingPageLifecycleObservers<Content: View>(_ content: Content) -> some View {
        content
        .onAppear {
            isAppeared = true
            updateTimer()
            routeMeetingNotificationIfNeeded()
            Task { @MainActor in
                // 先完成页面首帧和 Tab 动画，再进行城市与参与者读取。
                await Task.yield()
                guard isAppeared else { return }
                await loadParticipants()
            }
        }
        .onDisappear {
            isAppeared = false
            updateTimer()
            cancelSystemCalendarRefresh()
        }
        .onChange(of: scenePhase) { _, _ in
            updateTimer()
            if scenePhase != .active {
                cancelSystemCalendarRefresh()
            }
        }
        .onChange(of: tabSelection?.wrappedValue) { _, _ in
            updateTimer()
            if !isSelectedTabRoot {
                cancelSystemCalendarRefresh()
            }
        }
    }

    private func meetingPageParticipantObservers<Content: View>(_ content: Content) -> some View {
        content
        .onChange(of: appEnvironment.citiesRevision) { _, newValue in
            if lastSeenCitiesRevision != newValue {
                Task { await loadParticipants() }
            }
        }
        .onChange(of: appEnvironment.settings.currentLocation) { _, _ in
            Task { await loadParticipants() }
        }
        .onChange(of: appEnvironment.settings.localWorkdayMask) { _, _ in
            Task { await loadParticipants() }
        }
        .onChange(of: appEnvironment.settings.localWorkHours) { _, _ in
            Task { await loadParticipants() }
        }
        .onChange(of: participantGroupCoordinator.groups) { _, groups in
            viewModel.reconcileAppliedGroup(with: groups)
        }
        .onChange(of: notificationNavigation.pendingMeetingID) { _, _ in
            routeMeetingNotificationIfNeeded()
        }
    }

    private func meetingPageCalendarObservers<Content: View>(_ content: Content) -> some View {
        content
        .onChange(of: isAvoidExistingSchedulesEnabled) { _, isEnabled in
            if !isEnabled {
                cancelSystemCalendarRefresh()
                systemCalendarBusyIntervals = []
                syncBusyIntervalsToViewModel()
            }
        }
        .task(id: inAppBusyRefreshIdentity) {
            await refreshInAppBusyIntervals()
        }
        .task(id: systemCalendarRefreshIdentity) {
            await refreshSystemCalendarBusyIntervals(refreshing: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            scheduleSystemCalendarChangeRefresh()
        }
        .onReceive(appEnvironment.$currentDate) { date in
            viewModel.updateCurrentDate(date)
        }
    }

    private func meetingPagePresentation<Content: View>(_ content: Content) -> some View {
        content
        .sheet(item: $selectedWindow) { window in
            meetingWindowDetailSheet(window)
        }
        .sheet(isPresented: $isShowingParticipantGroups) {
            MeetingParticipantGroupSheet(
                viewModel: viewModel,
                coordinator: participantGroupCoordinator,
                onApplied: { groupName in
                    toastMessage = String(
                        format: String(localized: "meeting.groups.apply.success"),
                        groupName
                    )
                }
            )
        }
        .sheet(
            isPresented: $avoidanceController.showProPaywall,
            onDismiss: {
                avoidanceController.handleProPaywallDismissed(
                    isProUnlocked: proAccessService.isUnlocked
                )
            }
        ) {
            ProPaywallView()
        }
        .alert(
            avoidanceController.calendarAccessAlert?.title ?? "",
            isPresented: Binding(
                get: { avoidanceController.calendarAccessAlert != nil },
                set: { if !$0 { avoidanceController.calendarAccessAlert = nil } }
            ),
            presenting: avoidanceController.calendarAccessAlert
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
        .toast(message: $toastMessage)
        .navigationDestination(isPresented: $showMeetingRecords) {
            MeetingListView(highlightMeetingID: highlightedMeetingID)
        }
    }

    private func meetingWindowDetailSheet(_ window: MeetingAvailabilityWindow) -> some View {
        MeetingWindowDetailSheet(
            window: window,
            meetingDate: viewModel.meetingDate,
            use24Hour: use24Hour,
            localTimezoneId: viewModel.localTimezoneId,
            busyIntervals: viewModel.busyIntervals,
            shareParticipants: viewModel.selectedParticipants.map {
                MeetingCalendarParticipant(
                    cityName: $0.cityName,
                    cityEn: $0.cityEn,
                    timezoneId: $0.timezoneId,
                    customName: $0.customName,
                    isLocal: $0.isLocal
                )
            },
            makeDetail: { startDate, durationMinutes in
                viewModel.slotDetail(
                    startDate: startDate,
                    durationMinutes: durationMinutes,
                    use24Hour: use24Hour
                )
            },
            onScheduleCreated: {
                viewModel.saveSelectedParticipantIDs()
                toastMessage = String(localized: "meeting.schedule.success")
            },
            onSystemCalendarSaved: {
                viewModel.saveSelectedParticipantIDs()
                toastMessage = String(localized: "meeting.calendar.saved")
                Task { @MainActor in
                    await refreshSystemCalendarBusyIntervals(refreshing: true)
                }
            }
        )
        .presentationDetents([.large])
    }

    var body: some View {
        if embedsNavigationStack {
            NavigationStack {
                meetingContent
            }
        } else {
            meetingContent
        }
    }

    // MARK: - 城市与工作时段重叠卡片

    private var participantOverlapCard: some View {
        CardView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    Text(String(localized: "meeting.participants.title"))
                        .font(.headline)

                    Spacer(minLength: 8)

                    Button {
                        isShowingParticipantGroups = true
                    } label: {
                        HStack(spacing: 4) {
                            Text(String(localized: "meeting.groups.entry"))
                            ProBadge(showsText: false)
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("meeting.participantGroups.entry")
                }
                Text(String(localized: "meeting.participants.subtitle"))
                    .font(.caption)
                    .foregroundColor(.secondary)

                VStack(spacing: 8) {
                    ForEach(viewModel.participants) { participant in
                        participantChip(participant)
                    }
                }

                if viewModel.selectedParticipants.count > 1 {
                    Divider()
                    currentContactStatusRow
                }

                if viewModel.participants.count <= 1 {
                    Text(String(localized: "meeting.participants.hint"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private var currentContactStatusRow: some View {
        let status = viewModel.currentContactStatus
        let presentation = currentContactStatusPresentation(status)

        return HStack(spacing: 8) {
            Image(systemName: presentation.icon)
                .font(.caption.weight(.semibold))
            Text(presentation.text)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(presentation.color)
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("meeting.current.status")
    }

    private func currentContactStatusPresentation(
        _ status: MeetingCurrentContactStatus
    ) -> (text: String, icon: String, color: Color) {
        switch status {
        case .availableNow:
            return (
                String(localized: "meeting.current.available"),
                "phone.fill",
                .green
            )
        case .next(let date):
            let nextText = DateDisplayFormat.relativeDateTime(
                date,
                relativeTo: viewModel.currentDate,
                timezone: TimeZone(identifier: viewModel.localTimezoneId) ?? .current,
                use24Hour: use24Hour
            )
            return (
                String(format: String(localized: "meeting.current.next"), nextText),
                "clock",
                Color.accentColor
            )
        case .unavailable:
            return (
                String(localized: "meeting.current.none"),
                "clock.badge.exclamationmark",
                .secondary
            )
        }
    }

    private func participantChip(_ participant: MeetingParticipant) -> some View {
        let isSelected = viewModel.selectedIDs.contains(participant.id)
        return Button {
            withAnimation(.snappy(duration: 0.2)) {
                viewModel.toggleParticipant(participant)
            }
        } label: {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.subheadline)
                    .foregroundStyle(isSelected ? Color.accentColor : Color(.systemGray3))

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 6) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(
                                CityDisplay.primaryName(
                                    cityName: participant.cityName,
                                    cityEn: participant.cityEn,
                                    customName: participant.customName
                                )
                            )
                            .font(.subheadline.weight(.medium))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)

                            if let secondary = CityDisplay.secondaryName(
                                cityName: participant.cityName,
                                cityEn: participant.cityEn,
                                customName: participant.customName
                            ) {
                                Text(secondary)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        if participant.isLocal {
                            Text(String(localized: "meeting.local.badge"))
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.15))
                                .cornerRadius(4)
                        }

                        Spacer(minLength: 0)

                        dayNightBadge(for: participant)
                    }

                    (
                        Text(participant.workdays.summary)
                            .fontWeight(.semibold)
                        + Text(" · ")
                        + Text(workingHoursText(for: participant))
                            .monospacedDigit()
                    )
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineSpacing(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("meeting.participant.schedule")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(isSelected ? Color.accentColor.opacity(0.10) : Color(.systemGray6))
            .cornerRadius(12)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? Color.accentColor.opacity(0.35) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func dayNightBadge(for participant: MeetingParticipant) -> some View {
        let isDaytime = isDaytime(for: participant)
        return Text(currentTimeText(for: participant))
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(isDaytime ? Color(red: 110 / 255.0, green: 168 / 255.0, blue: 220 / 255.0) : Color(red: 23 / 255.0, green: 55 / 255.0, blue: 94 / 255.0))
        .foregroundColor(.white)
        .clipShape(Capsule())
        .accessibilityLabel(String(localized: isDaytime ? "accessibility.daytime" : "accessibility.nighttime"))
    }

    private func isDaytime(for participant: MeetingParticipant) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: participant.timezoneId) ?? .current
        let hour = calendar.component(.hour, from: viewModel.currentDate)
        return hour >= 6 && hour < 18
    }

    private func workingHoursText(for participant: MeetingParticipant) -> String {
        "\(MinuteTime.text(participant.workStartMinutes))–\(MinuteTime.text(participant.workEndMinutes))"
    }

    private func currentTimeText(for participant: MeetingParticipant) -> String {
        if use24Hour {
            return timezoneService.getLocalTime24(timezoneId: participant.timezoneId, date: viewModel.currentDate) ?? ""
        }
        return timezoneService.getLocalTime12(timezoneId: participant.timezoneId, date: viewModel.currentDate) ?? ""
    }

    // MARK: - 协调设置卡片

    private func settingsCard(layout: MeetingDateWindowLayout) -> some View {
        CardView {
            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: avoidExistingSchedulesBinding) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(String(localized: "meeting.avoidExisting.title"))
                                .font(.subheadline.weight(.medium))
                                ProBadge(showsText: false)
                        }
                        Text(String(localized: "meeting.avoidExisting.subtitle"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(.accentColor)
                .disabled(avoidanceController.isRequestingCalendarAccess)
                .accessibilityIdentifier("meeting.settings.avoidExistingSchedules")

                Divider()

                HStack(spacing: 12) {
                    Text(String(localized: "meeting.settings.range"))
                        .font(.headline)
                        .accessibilityIdentifier("meeting.settings.date")
                    Spacer(minLength: 0)
                    Text(String(localized: "meeting.date.window.caption"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                dateWindowStrip(layout: layout)
            }
        }
    }

    private func dateWindowStrip(layout: MeetingDateWindowLayout) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: layout.cardSpacing) {
                ForEach(viewModel.dateAvailability) { availability in
                    let isSelected = isSameLocalDay(availability.date, viewModel.meetingDate)
                    let statusColor = dateAvailabilityColor(availability.status)

                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            viewModel.meetingDate = availability.date
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Text(dateCardCaption(availability.date))
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)

                            Text(dayNumberText(availability.date))
                                .font(.headline.weight(.semibold))
                                .monospacedDigit()

                            Text(dateAvailabilityLabel(availability.status))
                                .font(.caption2.weight(.semibold))
                                .multilineTextAlignment(.center)
                                .lineLimit(2, reservesSpace: true)
                                .minimumScaleFactor(0.5)
                                .fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(statusColor)
                        }
                        .foregroundStyle(Color.primary)
                        .frame(width: layout.cardWidth)
                        .padding(.vertical, 7)
                        .background(Color(.systemGray6))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    isSelected ? Color.accentColor : statusColor.opacity(0.18),
                                    lineWidth: isSelected ? 2.5 : 1
                                )
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(dateOptionAccessibilityLabel(availability))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .accessibilityIdentifier("meeting.settings.dateWindow")
        .accessibilityHint(String(localized: "meeting.date.window.hint"))
    }

    private func dateCardCaption(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: viewModel.localTimezoneId) ?? .current
        let today = calendar.startOfDay(for: viewModel.currentDate)
        let dayDiff = calendar.dateComponents(
            [.day],
            from: today,
            to: calendar.startOfDay(for: date)
        ).day ?? 0
        if dayDiff == 0 {
            return String(localized: "meeting.date.today")
        }
        if dayDiff == 1 {
            return String(localized: "meeting.date.tomorrow")
        }
        return DateDisplayFormat.localizedWeekday(
            date,
            timezone: calendar.timeZone
        )
    }

    private func dayNumberText(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: viewModel.localTimezoneId) ?? .current
        return String(calendar.component(.day, from: date))
    }

    private func dateAvailabilityLabel(
        _ status: MeetingDateAvailabilityStatus
    ) -> String {
        switch status {
        case .allContactable:
            return String(localized: "meeting.date.status.contactable")
        case .needsCoordination:
            return String(localized: "meeting.date.status.coordinate")
        case .unavailable:
            return String(localized: "meeting.date.status.unavailable")
        }
    }

    private func dateAvailabilityColor(
        _ status: MeetingDateAvailabilityStatus
    ) -> Color {
        switch status {
        case .allContactable:
            return .green
        case .needsCoordination:
            return .orange
        case .unavailable:
            return .secondary
        }
    }

    private func dateOptionAccessibilityLabel(
        _ availability: MeetingDateAvailability
    ) -> String {
        let dateText = timezoneService.getLocalDateWithWeekday(
            timezoneId: viewModel.localTimezoneId,
            date: availability.date
        ) ?? dateLabel(availability.date)
        let windowCount = availability.allContactableWindowCount + availability.coordinatedWindowCount
        if windowCount == 1 {
            return String(
                format: String(localized: "meeting.date.option.accessibility.one"),
                dateText,
                dateAvailabilityLabel(availability.status)
            )
        }
        return String(
            format: String(localized: "meeting.date.option.accessibility.many"),
            dateText,
            dateAvailabilityLabel(availability.status),
            windowCount
        )
    }

    private func isSameLocalDay(_ lhs: Date, _ rhs: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: viewModel.localTimezoneId) ?? .current
        return calendar.isDate(lhs, inSameDayAs: rhs)
    }

    /// 日期显示：今天/明天显示特殊文案，其余按「年/月/日 周几」展示。
    private func dateLabel(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: viewModel.localTimezoneId) ?? .current
        let today = calendar.startOfDay(for: viewModel.currentDate)
        let dayDiff = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? 0
        if dayDiff == 0 {
            return String(localized: "meeting.date.today")
        }
        if dayDiff == 1 {
            return String(localized: "meeting.date.tomorrow")
        }
        return timezoneService.getLocalDateWithWeekday(
            timezoneId: viewModel.localTimezoneId,
            date: date
        ) ?? ""
    }

    // MARK: - 共同可联系时段卡片

    private var windowsCard: some View {
        CardView {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(localized: "meeting.windows.title"))
                    .font(.headline)
                    .accessibilityIdentifier("meeting.windows.title")

                if viewModel.windows.isEmpty {
                    Text(String(localized: "meeting.windows.empty"))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 8) {
                        ForEach(viewModel.windows) { window in
                            windowRow(window)
                        }
                    }
                }
            }
        }
    }

    private func windowRow(_ window: MeetingAvailabilityWindow) -> some View {
        Button {
            selectedWindow = window
        } label: {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(windowRangeText(window))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .layoutPriority(2)

                    Text(String(
                        format: String(localized: "meeting.windows.capacity"),
                        meetingDurationText(window.availableMinutes)
                    ))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                }
                Spacer(minLength: 0)
                windowTierBadge(window)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Color(.systemGray3))
                    .fixedSize()
            }
            .padding(.leading, 8)
            .padding(.trailing, 12)
            .padding(.vertical, 10)
            .background(Color(.systemGray6).opacity(0.55))
            .cornerRadius(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("meeting.window.option")
        .padding(.vertical, 10)
    }

    private func windowTierBadge(_ window: MeetingAvailabilityWindow) -> some View {
        let status = tierBadgeStatus(window)
        let text = status.text
        let color = status.color
        return Text(text)
            .font(.caption2.weight(.semibold))
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .minimumScaleFactor(0.75)
            .multilineTextAlignment(.center)
            .layoutPriority(-1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14))
            .foregroundColor(color)
            .cornerRadius(6)
    }

    // MARK: - 时间格式化

    /// 本地时间字符串（按用户 12/24 小时偏好）
    private func formatLocalTime(_ date: Date) -> String {
        if use24Hour {
            return timezoneService.getLocalTime24(timezoneId: viewModel.localTimezoneId, date: date) ?? ""
        }
        return timezoneService.getLocalTime12(timezoneId: viewModel.localTimezoneId, date: date) ?? ""
    }

    /// 档期状态时段标题：展示状态持续的本地起止区间
    private func windowRangeText(_ window: MeetingAvailabilityWindow) -> String {
        "\(formatLocalTime(window.startDate))–\(formatLocalTime(window.endDate))"
    }

}

private func tierBadgeStatus(_ window: MeetingAvailabilityWindow) -> (text: String, color: Color) {
    switch window.tier {
    case 0:
        return (String(localized: "meeting.slots.tier.all"), .green)
    case 1:
        let key = window.awakeCount == 1
            ? "meeting.slots.tier.offwork.one"
            : "meeting.slots.tier.offwork.many"
        let text = String(
            format: String(localized: String.LocalizationValue(key)),
            window.awakeCount
        )
        return (text, .orange)
    default:
        let key = window.sleepingCount == 1
            ? "meeting.slots.tier.sleeping.one"
            : "meeting.slots.tier.sleeping.many"
        let text = String(
            format: String(localized: String.LocalizationValue(key)),
            window.sleepingCount
        )
        return (text, Color(.systemGray))
    }
}

private func meetingDurationText(_ minutes: Int) -> String {
    let hours = minutes / 60
    let remainingMinutes = minutes % 60
    if hours > 0, remainingMinutes > 0 {
        return String(
            format: String(localized: "meeting.duration.hoursMinutes"),
            hours,
            remainingMinutes
        )
    }
    if hours > 0 {
        return String(format: String(localized: "meeting.duration.hours"), hours)
    }
    return String(
        format: String(localized: "meeting.settings.duration.format"),
        remainingMinutes
    )
}

// MARK: - 时段详情弹层

private struct MeetingWindowDetailSheet: View {
    let window: MeetingAvailabilityWindow
    let meetingDate: Date
    let use24Hour: Bool
    let localTimezoneId: String
    let busyIntervals: [MeetingBusyInterval]
    let shareParticipants: [MeetingCalendarParticipant]
    let makeDetail: (Date, Int) -> MeetingSlotDetail
    let onScheduleCreated: () -> Void
    let onSystemCalendarSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selectedStartDate: Date
    @State private var selectedEndDate: Date
    @State private var sharePayload: MeetingSharePayload?
    @State private var schedulePayload: MeetingSharePayload?
    @State private var calendarEditorContext: MeetingCalendarEditorContext?
    @State private var calendarAlert: MeetingScheduleAlert?
    @State private var isPreparingSystemCalendar = false

    init(
        window: MeetingAvailabilityWindow,
        meetingDate: Date,
        use24Hour: Bool,
        localTimezoneId: String,
        busyIntervals: [MeetingBusyInterval],
        shareParticipants: [MeetingCalendarParticipant],
        makeDetail: @escaping (Date, Int) -> MeetingSlotDetail,
        onScheduleCreated: @escaping () -> Void,
        onSystemCalendarSaved: @escaping () -> Void
    ) {
        self.window = window
        self.meetingDate = meetingDate
        self.use24Hour = use24Hour
        self.localTimezoneId = localTimezoneId
        self.busyIntervals = busyIntervals
        self.shareParticipants = shareParticipants
        self.makeDetail = makeDetail
        self.onScheduleCreated = onScheduleCreated
        self.onSystemCalendarSaved = onSystemCalendarSaved

        let initialStarts = MeetingPlannerService.startTimes(
            in: window,
            durationMinutes: MinuteTime.stepMinutes,
            localTimezoneId: localTimezoneId,
            busyIntervals: busyIntervals
        )
        let initialStart = initialStarts.first ?? window.startDate
        let initialEndOptions = MeetingPlannerService.endTimes(
            from: initialStart,
            in: window,
            localTimezoneId: localTimezoneId,
            busyIntervals: busyIntervals
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: localTimezoneId) ?? .current
        let defaultMinutes = min(
            60,
            max(
                MeetingPlannerService.availableMinutes(
                    in: window,
                    localTimezoneId: localTimezoneId,
                    busyIntervals: busyIntervals
                ),
                MinuteTime.stepMinutes
            )
        )
        let proposedEnd = MinuteTime.date(
            byAddingWallClockMinutes: defaultMinutes,
            to: initialStart,
            calendar: calendar
        ) ?? window.endDate
        let initialEnd = initialEndOptions.last(where: { $0 <= proposedEnd })
            ?? initialEndOptions.first
            ?? initialStart
        _selectedStartDate = State(initialValue: initialStart)
        _selectedEndDate = State(initialValue: initialEnd)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    overviewCard
                    if hasValidSelection {
                        timeSelectionCard
                        cityTimeCard
                    } else {
                        unavailableTimeCard
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
                .appCentered(
                    maxWidth: AppPageWidth.content,
                    iphoneMaxWidth: 760,
                    horizontalPadding: 16
                )
            }
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom) {
                bottomActionBar
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                AppToolbarItem(placement: .topBarLeading) {
                    AppNavigationIconButton(
                        systemImage: "xmark",
                        accessibilityLabel: String(localized: "common.close"),
                        accessibilityIdentifier: "meeting.detail.close",
                        action: { dismiss() }
                    )
                }
                AppToolbarItem(placement: .topBarTrailing) {
                    AppNavigationIconButton(
                        systemImage: "square.and.arrow.up",
                        accessibilityLabel: String(localized: "meeting.detail.share"),
                        accessibilityIdentifier: "meeting.detail.share",
                        action: shareSelectedSlot
                    )
                    .disabled(!hasValidSelection)
                }
            }
            .sheet(item: $sharePayload) { payload in
                MeetingShareSheet(payload: payload)
            }
            .sheet(item: $schedulePayload) { payload in
                MeetingScheduleSheet(
                    payload: payload
                ) {
                    onScheduleCreated()
                    dismiss()
                }
            }
            .alert(
                calendarAlert?.title ?? "",
                isPresented: Binding(
                    get: { calendarAlert != nil },
                    set: { if !$0 { calendarAlert = nil } }
                ),
                presenting: calendarAlert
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
            .fullScreenCover(item: $calendarEditorContext) { editorContext in
                MeetingCalendarEventEditorView(
                    editorContext: editorContext,
                    onSaved: {
                        calendarEditorContext = nil
                        onSystemCalendarSaved()
                        dismiss()
                    },
                    onCanceled: {
                        calendarEditorContext = nil
                    }
                )
            }
            .onChange(of: busyIntervals) { _, _ in
                synchronizeSelectionWithAvailability()
            }
            .interactiveDismissDisabled(
                isPreparingSystemCalendar || calendarEditorContext != nil
            )
        }
    }

    private func shareSelectedSlot() {
        guard hasValidSelection else { return }
        sharePayload = selectedPayload
    }

    private func createInAppSchedule() {
        guard hasValidSelection else { return }
        schedulePayload = selectedPayload
    }

    private func addToSystemCalendar() {
        guard hasValidSelection,
              !isPreparingSystemCalendar,
              calendarEditorContext == nil else {
            return
        }
        let event = selectedPayload.event
        isPreparingSystemCalendar = true

        Task { @MainActor in
            defer { isPreparingSystemCalendar = false }

            let preferredLeadTime = 10
            let leadTimeMinutes = MeetingReminderTiming.isAvailable(
                startDate: event.startDate,
                durationMinutes: event.durationMinutes,
                recurrence: nil,
                leadTimeMinutes: preferredLeadTime
            ) ? preferredLeadTime : nil

            do {
                calendarEditorContext = try await MeetingCalendarService.shared.prepareEditor(
                    event: event,
                    leadTimeMinutes: leadTimeMinutes
                )
            } catch let error as MeetingCalendarServiceError {
                calendarAlert = MeetingScheduleAlert(
                    title: error == .accessDenied
                        ? String(localized: "meeting.calendar.permission.title")
                        : String(localized: "meeting.calendar.failed.title"),
                    message: error.localizedDescription,
                    showsSettingsAction: error.requiresSettingsAction
                )
            } catch {
                calendarAlert = MeetingScheduleAlert(
                    title: String(localized: "meeting.calendar.failed.title"),
                    message: String(localized: "meeting.calendar.error.openEditor")
                )
            }
        }
    }

    private var selectedPayload: MeetingSharePayload {
        MeetingSharePayload(
            event: MeetingCalendarEvent(
                uid: UUID().uuidString,
                startDate: selectedStartDate,
                durationMinutes: selectedDurationMinutes,
                localTimezoneId: localTimezoneId,
                participants: shareParticipants
            ),
            use24Hour: use24Hour
        )
    }

    private var overviewCard: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                Text(windowRangeText)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .layoutPriority(2)

                Text(
                    String(
                        format: String(localized: "meeting.windows.capacity"),
                        meetingDurationText(availableMinutes)
                    )
                )
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
            }

            Spacer(minLength: 0)
            statusBadge
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .background(Color(.systemGray6).opacity(0.55))
        .cornerRadius(12)
    }

    private var timeSelectionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(String(localized: "meeting.detail.time"))
                    .font(.headline)

                Spacer(minLength: 8)

                Text(String(localized: "meeting.detail.time.adjustable"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
            }

            HStack(spacing: 8) {
                timeMenu(
                    title: String(localized: "meeting.detail.start"),
                    selection: selectedStartDate,
                    options: startOptions,
                    identifier: "meeting.detail.startTime"
                ) { selectStartDate($0) }

                Image(systemName: "arrow.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                timeMenu(
                    title: String(localized: "meeting.detail.end"),
                    selection: selectedEndDate,
                    options: endOptions,
                    identifier: "meeting.detail.endTime"
                ) { selectedEndDate = $0 }
            }

            Text(meetingDurationText(selectedDurationMinutes))
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.secondary)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityIdentifier("meeting.detail.duration")
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1)
        }
    }

    private var cityTimeCard: some View {
        let detail = makeDetail(selectedStartDate, selectedDurationMinutes)
        return VStack(spacing: 0) {
            Text("\(meetingDateString) \(meetingTimeText(selectedStartDate))")
                .font(.title3.weight(.semibold))
                .foregroundColor(.primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .accessibilityIdentifier("meeting.detail.selectedTime")

            Divider()

            Text(String(localized: "meeting.detail.subtitle"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

            ForEach(detail.rows) { row in
                cityRow(row)
                if row.id != detail.rows.last?.id {
                    Divider()
                        .padding(.leading, 16)
                }
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private func cityRow(_ row: MeetingSlotRow) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(
                        CityDisplay.primaryName(
                            cityName: row.cityName,
                            cityEn: row.cityEn,
                            customName: row.customName
                        )
                    )
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if row.isLocal {
                        Text(String(localized: "meeting.local.badge"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15))
                            .clipShape(Capsule())
                    }
                }
                if let secondary = CityDisplay.secondaryName(
                    cityName: row.cityName,
                    cityEn: row.cityEn,
                    customName: row.customName
                ) {
                    Text(secondary)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 5) {
                Text(row.timeText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)

                Text(stateLabel(row.state))
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(stateColor(row.state))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(stateColor(row.state).opacity(0.13))
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var statusBadge: some View {
        let status = tierBadgeStatus(window)

        return Text(status.text)
            .font(.caption2.weight(.semibold))
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .minimumScaleFactor(0.75)
            .multilineTextAlignment(.center)
            .layoutPriority(-1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(status.color.opacity(0.14))
            .foregroundColor(status.color)
            .cornerRadius(6)
    }

    private var bottomActionBar: some View {
        HStack(spacing: 12) {
            detailActionButton(
                title: String(localized: "meeting.schedule.action.systemCalendar"),
                systemImage: "calendar.badge.plus",
                foreground: .accentColor,
                background: Color(uiColor: .secondarySystemGroupedBackground),
                border: .accentColor,
                isLoading: isPreparingSystemCalendar,
                isEnabled: hasValidSelection && !isPreparingSystemCalendar,
                accessibilityIdentifier: "meeting.detail.addToSystemCalendar"
            ) {
                addToSystemCalendar()
            }

            detailActionButton(
                title: String(localized: "meeting.schedule.action.inAppReminder"),
                systemImage: "bell.badge",
                foreground: .white,
                background: .accentColor,
                isLoading: false,
                isEnabled: hasValidSelection && !isPreparingSystemCalendar,
                accessibilityIdentifier: "meeting.detail.createInApp"
            ) {
                createInAppSchedule()
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 12)
        .appCentered(
            maxWidth: AppPageWidth.content,
            iphoneMaxWidth: 760,
            horizontalPadding: 16
        )
        .background(.bar)
    }

    private func detailActionButton(
        title: String,
        systemImage: String,
        foreground: Color,
        background: Color,
        border: Color? = nil,
        isLoading: Bool,
        isEnabled: Bool,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(foreground)
                        .frame(width: 18, height: 18)
                } else {
                    Image(systemName: systemImage)
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 18, height: 18)
                }

                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                if let border {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(border, lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || isLoading)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
            return
        }
        UIApplication.shared.open(url)
    }

    private func startTimeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.timeZone = TimeZone(identifier: localTimezoneId) ?? .current
        formatter.dateFormat = use24Hour ? "HH:mm" : "h:mm a"
        return formatter.string(from: date)
    }

    private func meetingTimeText(_ date: Date) -> String {
        "\(startTimeText(date))–\(startTimeText(selectedEndDate))"
    }

    /// 会议日期格式化：2026/09/01 周二（按本地时区）。
    private var meetingDateString: String {
        DateDisplayFormat.dateWithWeekday(
            meetingDate,
            timezone: TimeZone(identifier: localTimezoneId) ?? .current
        )
    }

    private func stateColor(_ state: MeetingParticipantState) -> Color {
        switch state {
        case .working: return .green
        case .awake: return .orange
        case .sleeping: return Color(.systemGray)
        }
    }

    private func stateLabel(_ state: MeetingParticipantState) -> String {
        switch state {
        case .working: return String(localized: "meeting.state.working")
        case .awake: return String(localized: "meeting.state.offwork")
        case .sleeping: return String(localized: "meeting.state.sleeping")
        }
    }

    private var startOptions: [Date] {
        MeetingPlannerService.startTimes(
            in: window,
            durationMinutes: MinuteTime.stepMinutes,
            localTimezoneId: localTimezoneId,
            busyIntervals: busyIntervals
        )
    }

    private var endOptions: [Date] {
        MeetingPlannerService.endTimes(
            from: selectedStartDate,
            in: window,
            localTimezoneId: localTimezoneId,
            busyIntervals: busyIntervals
        )
    }

    private var availableMinutes: Int {
        MeetingPlannerService.availableMinutes(
            in: window,
            localTimezoneId: localTimezoneId,
            busyIntervals: busyIntervals
        )
    }

    private var hasValidSelection: Bool {
        guard !startOptions.isEmpty, !endOptions.isEmpty else {
            return false
        }
        return selectedStartDate >= window.startDate
            && selectedStartDate < window.endDate
            && selectedEndDate > selectedStartDate
            && selectedEndDate <= window.endDate
            && !MeetingPlannerService.isRangeBusy(
                startDate: selectedStartDate,
                endDate: selectedEndDate,
                busyIntervals: busyIntervals
            )
    }

    private var selectedDurationMinutes: Int {
        max(Int(selectedEndDate.timeIntervalSince(selectedStartDate) / 60), 0)
    }

    private func selectStartDate(_ newStart: Date) {
        let previousStart = selectedStartDate
        let previousEnd = selectedEndDate
        selectedStartDate = newStart
        selectedEndDate = adjustedEndDate(
            previousStart: previousStart,
            newStart: newStart,
            previousEnd: previousEnd
        )
    }

    private func synchronizeSelectionWithAvailability() {
        guard let firstStart = startOptions.first else {
            selectedEndDate = selectedStartDate
            return
        }

        if !startOptions.contains(selectedStartDate) {
            selectStartDate(firstStart)
            return
        }

        if !endOptions.contains(selectedEndDate) {
            selectedEndDate = adjustedEndDate(
                previousStart: selectedStartDate,
                newStart: selectedStartDate,
                previousEnd: selectedEndDate
            )
        }
    }

    private func adjustedEndDate(
        previousStart: Date,
        newStart: Date,
        previousEnd: Date
    ) -> Date {
        let previousDuration = max(
            Int(previousEnd.timeIntervalSince(previousStart) / 60),
            MinuteTime.stepMinutes
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: localTimezoneId) ?? .current
        let desiredEnd = MinuteTime.date(
            byAddingWallClockMinutes: previousDuration,
            to: newStart,
            calendar: calendar
        ) ?? window.endDate
        let validEnds = MeetingPlannerService.endTimes(
            from: newStart,
            in: window,
            localTimezoneId: localTimezoneId,
            busyIntervals: busyIntervals
        )
        if validEnds.contains(desiredEnd) {
            return desiredEnd
        }
        return validEnds.last(where: { $0 <= desiredEnd })
            ?? validEnds.first
            ?? newStart
    }

    private func timeMenu(
        title: String,
        selection: Date,
        options: [Date],
        identifier: String,
        onSelect: @escaping (Date) -> Void
    ) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.systemGray6))

            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.12), lineWidth: 1)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(Color.accentColor)
                }

                Text(startTimeText(selection))
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            Menu {
                ForEach(options, id: \.self) { option in
                    Button(startTimeText(option)) {
                        onSelect(option)
                    }
                }
            } label: {
                Color.clear
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
            .accessibilityLabel("\(title), \(startTimeText(selection))")
            .frame(maxWidth: .infinity, minHeight: 64)
        }
    }

    private var windowRangeText: String {
        "\(startTimeText(window.startDate))–\(startTimeText(window.endDate))"
    }

    private var unavailableTimeCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.title2)
                .foregroundStyle(.secondary)

            Text(String(localized: "meeting.detail.unavailable"))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("meeting.detail.unavailable")
    }
}

struct MeetingDateWindowLayout: Equatable {
    let cardWidth: CGFloat
    let cardSpacing: CGFloat

    init(widthClass: AppWidthClass, usesTabletLayout: Bool) {
        guard usesTabletLayout else {
            cardWidth = 50
            cardSpacing = 4
            return
        }

        switch widthClass {
        case .compact:
            cardWidth = 44
            cardSpacing = 4
        case .regular:
            cardWidth = 68
            cardSpacing = 8
        case .wide:
            cardWidth = 72
            cardSpacing = 8
        }
    }
}

// MARK: - 卡片容器

private struct CardView<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground))
            .cornerRadius(16)
            .shadow(color: Color.black.opacity(0.03), radius: 4)
    }
}

#Preview {
    MeetingView()
        .environmentObject(AppEnvironment())
        .environmentObject(CityDataCoordinator())
        .environmentObject(MeetingParticipantGroupCoordinator())
        .environmentObject(ProAccessService())
        .environmentObject(MeetingAvoidanceService.shared)
}
