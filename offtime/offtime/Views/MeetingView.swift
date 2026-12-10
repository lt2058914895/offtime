import SwiftUI
import SwiftData

/// 跨时区共同时段查询：勾选城市 + 设置时长与日期 → 生成共同可联系时间 → 可选分享或安排会议。
struct MeetingView: View {
    @StateObject private var viewModel = MeetingViewModel()
    @EnvironmentObject private var appEnvironment: AppEnvironment
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @State private var lastSeenCitiesRevision: Int = 0
    @State private var selectedGroup: MeetingSlotGroup?
    @State private var toastMessage: String?
    @State private var showMeetingRecords = false
    @State private var highlightedMeetingID: UUID?
    @State private var isAppeared = false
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
        let localTimezoneId = appEnvironment.settings.currentCityTimezoneId ?? TimeZone.current.identifier
        await viewModel.loadParticipants(
            localTimezoneId: localTimezoneId,
            localCityName: appEnvironment.settings.currentCityName,
            localCityEn: appEnvironment.settings.currentCityEn,
            localWorkHours: appEnvironment.settings.localWorkHours,
            localWorkdays: appEnvironment.settings.localWorkdays
        )
        lastSeenCitiesRevision = appEnvironment.citiesRevision
    }

    private func routeMeetingNotificationIfNeeded() {
        guard let meetingID = notificationNavigation.pendingMeetingID else { return }
        highlightedMeetingID = meetingID
        showMeetingRecords = true
        notificationNavigation.clearMeeting()
    }

    private var meetingContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                participantOverlapCard
                settingsCard
                slotsCard
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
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
        }
        .onChange(of: scenePhase) { _, _ in
            updateTimer()
        }
        .onChange(of: tabSelection?.wrappedValue) { _, _ in
            updateTimer()
        }
        .onChange(of: appEnvironment.citiesRevision) { _, newValue in
            if lastSeenCitiesRevision != newValue {
                Task { await loadParticipants() }
            }
        }
        .onChange(of: appEnvironment.settings.currentCityTimezoneId) { _, _ in
            Task { await loadParticipants() }
        }
        .onChange(of: appEnvironment.settings.localWorkdayMask) { _, _ in
            Task { await loadParticipants() }
        }
        .onChange(of: appEnvironment.settings.localWorkHours) { _, _ in
            Task { await loadParticipants() }
        }
        .onChange(of: notificationNavigation.pendingMeetingID) { _, _ in
            routeMeetingNotificationIfNeeded()
        }
        .onReceive(appEnvironment.$currentDate) { date in
            viewModel.updateCurrentDate(date)
        }
        .sheet(item: $selectedGroup) { group in
            SlotDetailSheet(
                rangeText: groupRangeText(group),
                group: group,
                meetingDate: viewModel.meetingDate,
                use24Hour: use24Hour,
                localTimezoneId: viewModel.localTimezoneId,
                shareParticipants: viewModel.selectedParticipants.map {
                    MeetingCalendarParticipant(
                        cityName: $0.cityName,
                        cityEn: $0.cityEn,
                        timezoneId: $0.timezoneId
                    )
                },
                makeDetail: { startDate in
                    viewModel.slotDetail(
                        startDate: startDate,
                        durationMinutes: group.durationMinutes,
                        use24Hour: use24Hour
                    )
                },
                onScheduleCreated: {
                    toastMessage = String(localized: "meeting.schedule.success")
                }
            )
            .presentationDetents([.large])
        }
        .toast(message: $toastMessage)
        .navigationDestination(isPresented: $showMeetingRecords) {
            MeetingListView(highlightMeetingID: highlightedMeetingID)
        }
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
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(localized: "meeting.participants.title"))
                        .font(.headline)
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

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(String(localized: "meeting.overlap.all"))
                                .font(.headline)
                            Spacer(minLength: 8)
                            overlapStatusLabel
                        }
                        if viewModel.overlap.hourlyOverlap.contains(true) {
                            Text(String(localized: "meeting.overlap.subtitle"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            Text(String(localized: "meeting.overlap.subtitle.none"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        HoursBar(
                            hours: viewModel.overlap.halfHourlyOverlap,
                            color: .green,
                            markerHour: viewModel.overlap.currentLocalHour
                        )
                        hourScale
                    }
                }

                if viewModel.participants.count <= 1 {
                    Text(String(localized: "meeting.participants.hint"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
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
                        Text(CityDisplay.primaryName(cityName: participant.cityName, cityEn: participant.cityEn))
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)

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

                    HStack(alignment: .center, spacing: 8) {
                        Text("\(String(localized: "meeting.work.hours")): \(workingHoursText(for: participant))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .monospacedDigit()
                    }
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

    private var settingsCard: some View {
        CardView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text(String(localized: "meeting.settings.range"))
                        .font(.headline)
                        .accessibilityIdentifier("meeting.settings.date")
                    Spacer(minLength: 0)
                    Menu {
                        ForEach(viewModel.dateOptions, id: \.self) { option in
                            Button(dateLabel(option)) {
                                viewModel.meetingDate = option
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "calendar")
                                .foregroundColor(.secondary)
                            Text(dateLabel(viewModel.meetingDate))
                                .font(.body.weight(.semibold))
                                .fixedSize(horizontal: true, vertical: false)
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                        }
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(.systemGray6))
                        .cornerRadius(10)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "meeting.settings.duration"))
                        .font(.headline)
                        .accessibilityIdentifier("meeting.settings.duration")
                    Picker(String(localized: "meeting.settings.duration"), selection: $viewModel.durationMinutes) {
                        ForEach([30, 60, 90, 120], id: \.self) { minutes in
                            Text(String(format: String(localized: "meeting.settings.duration.format"), minutes))
                                .tag(minutes)
                        }
                    }
                    .pickerStyle(.segmented)
                    .tint(Color.accentColor)
                }

                if viewModel.hasRestDayOnMeetingDate {
                    Label(
                        String(localized: "meeting.workdays.restDayHint"),
                        systemImage: "calendar.badge.exclamationmark"
                    )
                    .font(.caption)
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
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

    // MARK: - 推荐可联系时间卡片

    private var slotsCard: some View {
        CardView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "meeting.slots.title"))
                        .font(.headline)
                    Text(String(localized: "meeting.slots.subtitle"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                if viewModel.slotGroups.isEmpty {
                    Text(String(localized: "meeting.slots.empty"))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 8) {
                        ForEach(viewModel.slotGroups) { group in
                            slotGroupRow(group)
                        }
                    }
                }
            }
        }
    }

    private func slotGroupRow(_ group: MeetingSlotGroup) -> some View {
        Button {
            selectedGroup = group
        } label: {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(groupStartRangeText(group))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .layoutPriority(2)

                    Text(String(
                        format: String(localized: "meeting.slots.start.meta"),
                        group.optionStartDates.count,
                        group.durationMinutes
                    ))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                }
                Spacer(minLength: 0)
                slotTierBadge(group)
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
        .padding(.vertical, 10)
    }

    private func slotTierBadge(_ group: MeetingSlotGroup) -> some View {
        let status = tierBadgeStatus(group)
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

    private var overlapStatusLabel: some View {
        let overlap = viewModel.overlap
        if overlap.isCurrentlyOverlapping {
            return Text(String(localized: "meeting.overlap.now"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.green)
        }
        if overlap.hourlyOverlap.contains(true) {
            return Text(String(localized: "meeting.overlap.available"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
        }
        return Text(String(localized: "meeting.overlap.none"))
            .font(.caption.weight(.semibold))
            .foregroundColor(.secondary)
    }

    /// 24 小时刻度：0/6/12/18 位于对应分段边界，24 贴右缘，与 HoursBar 的 24 个小段对齐
    private var hourScale: some View {
        let labels: [Int: String] = [0: "0", 6: "6", 12: "12", 18: "18", 23: "24"]
        return HStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { index in
                Text(labels[index] ?? "")
                    .lineLimit(1)
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: index == 23 ? .trailing : .leading)
            }
        }
        .font(.caption2)
        .foregroundColor(.secondary)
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
    private func groupRangeText(_ group: MeetingSlotGroup) -> String {
        return "\(formatLocalTime(group.startDate))–\(formatLocalTime(group.endDate))"
    }

    private func groupStartRangeText(_ group: MeetingSlotGroup) -> String {
        return groupRangeText(group)
    }

}

// MARK: - 48 个半小时色条

private struct HoursBar: View {
    let hours: [Bool]
    let color: Color
    let markerHour: Double?

    var body: some View {
        Canvas { context, size in
            let segmentCount = max(hours.count, 1)
            let segW = size.width / CGFloat(segmentCount)
            let height = size.height
            for segment in 0..<segmentCount {
                let rect = CGRect(
                    x: CGFloat(segment) * segW,
                    y: 0,
                    width: max(segW - 1, 1),
                    height: height
                )
                let segmentColor = hours[segment] ? color : Color(.systemGray5)
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(segmentColor))
            }
            if let markerHour {
                let x = CGFloat(markerHour) / 24 * size.width
                let marker = CGRect(x: x - 1, y: -2, width: 2, height: height + 4)
                context.fill(Path(roundedRect: marker, cornerRadius: 1), with: .color(.red))
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

private func tierBadgeStatus(_ group: MeetingSlotGroup) -> (text: String, color: Color) {
    switch group.tier {
    case 0:
        return (String(localized: "meeting.slots.tier.all"), .green)
    case 1:
        let key = group.awakeCount == 1
            ? "meeting.slots.tier.offwork.one"
            : "meeting.slots.tier.offwork.many"
        let text = String(
            format: String(localized: String.LocalizationValue(key)),
            group.awakeCount
        )
        return (text, .orange)
    default:
        let key = group.sleepingCount == 1
            ? "meeting.slots.tier.sleeping.one"
            : "meeting.slots.tier.sleeping.many"
        let text = String(
            format: String(localized: String.LocalizationValue(key)),
            group.sleepingCount
        )
        return (text, Color(.systemGray))
    }
}

// MARK: - 档期详情弹层

private struct SlotDetailSheet: View {
    let rangeText: String
    let group: MeetingSlotGroup
    let meetingDate: Date
    let use24Hour: Bool
    let localTimezoneId: String
    let shareParticipants: [MeetingCalendarParticipant]
    let makeDetail: (Date) -> MeetingSlotDetail
    let onScheduleCreated: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selectedStartDate: Date
    @State private var sharePayload: MeetingSharePayload?
    @State private var schedulePayload: MeetingSharePayload?

    init(
        rangeText: String,
        group: MeetingSlotGroup,
        meetingDate: Date,
        use24Hour: Bool,
        localTimezoneId: String,
        shareParticipants: [MeetingCalendarParticipant],
        makeDetail: @escaping (Date) -> MeetingSlotDetail,
        onScheduleCreated: @escaping () -> Void
    ) {
        self.rangeText = rangeText
        self.group = group
        self.meetingDate = meetingDate
        self.use24Hour = use24Hour
        self.localTimezoneId = localTimezoneId
        self.shareParticipants = shareParticipants
        self.makeDetail = makeDetail
        self.onScheduleCreated = onScheduleCreated
        _selectedStartDate = State(initialValue: group.optionStartDates.first ?? group.startDate)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    overviewCard
                    if group.optionStartDates.count > 1 {
                        startTimeSelector
                            .padding(.bottom, 16)
                    }
                    selectedTimeCard
                    cityTimeCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom) {
                bottomActionBar
            }
            .navigationTitle(String(localized: "meeting.detail.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                AppToolbarItem(placement: .topBarTrailing) {
                    AppNavigationIconButton(
                        systemImage: "xmark",
                        accessibilityLabel: String(localized: "common.close"),
                        action: { dismiss() }
                    )
                }
            }
            .sheet(item: $sharePayload) { payload in
                MeetingShareSheet(payload: payload)
            }
            .sheet(item: $schedulePayload) { payload in
                MeetingScheduleSheet(payload: payload) {
                    onScheduleCreated()
                    dismiss()
                }
            }
        }
    }

    private func shareSelectedSlot() {
        sharePayload = selectedPayload
    }

    private func createSchedule() {
        schedulePayload = selectedPayload
    }

    private var selectedPayload: MeetingSharePayload {
        MeetingSharePayload(
            event: MeetingCalendarEvent(
                uid: UUID().uuidString,
                startDate: selectedStartDate,
                durationMinutes: group.durationMinutes,
                localTimezoneId: localTimezoneId,
                participants: shareParticipants
            ),
            use24Hour: use24Hour
        )
    }

    private var overviewCard: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                Text(rangeText)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .layoutPriority(2)

                Text(
                    String(
                        format: String(localized: "meeting.slots.start.meta"),
                        group.optionStartDates.count,
                        group.durationMinutes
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

    private var selectedTimeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(meetingDateString)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.secondary)

            Text(meetingTimeText(selectedStartDate))
                .font(.system(.largeTitle, design: .rounded).weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private var startTimeSelector: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "meeting.detail.select.start"))
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .center)

            StartTimeFlowLayout(spacing: 8) {
                ForEach(group.optionStartDates, id: \.self) { startDate in
                    let isSelected = startDate == selectedStartDate
                    Button {
                        selectedStartDate = startDate
                    } label: {
                        Text(startTimeText(startDate))
                            .font(.subheadline.weight(isSelected ? .bold : .medium))
                            .monospacedDigit()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                isSelected
                                    ? Color.accentColor
                                    : Color(uiColor: .systemBackground)
                            )
                            .foregroundColor(isSelected ? .white : .primary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var cityTimeCard: some View {
        let detail = makeDetail(selectedStartDate)
        return VStack(spacing: 0) {
            Text(String(localized: "meeting.detail.subtitle"))
                .font(.subheadline.weight(.semibold))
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
                    Text(CityDisplay.primaryName(cityName: row.cityName, cityEn: row.cityEn))
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    if row.isLocal {
                        Text(String(localized: "meeting.local.badge"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15))
                            .clipShape(Capsule())
                    }
                }
                if let secondary = CityDisplay.secondaryName(cityName: row.cityName, cityEn: row.cityEn) {
                    Text(secondary)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 5) {
                Text(row.timeText)
                    .font(.body.weight(.bold))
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
        let status = tierBadgeStatus(group)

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
                title: String(localized: "meeting.detail.share"),
                foreground: .blue,
                background: .white,
                border: .blue
            ) {
                shareSelectedSlot()
            }

            detailActionButton(
                title: String(localized: "meeting.detail.add"),
                foreground: .white,
                background: .accentColor
            ) {
                createSchedule()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(.bar)
    }

    private func detailActionButton(
        title: String,
        foreground: Color,
        background: Color,
        border: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(foreground)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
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
    }

    private func startTimeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.timeZone = TimeZone(identifier: localTimezoneId) ?? .current
        formatter.dateFormat = use24Hour ? "HH:mm" : "h:mm a"
        return formatter.string(from: date)
    }

    private func meetingTimeText(_ date: Date) -> String {
        let end = date.addingTimeInterval(Double(group.durationMinutes) * 60)
        return "\(startTimeText(date))–\(startTimeText(end))"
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

private struct StartTimeFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }

            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            totalWidth = max(totalWidth, x - spacing)
        }

        let height = subviews.isEmpty ? 0 : y + rowHeight
        return CGSize(width: maxWidth.isFinite ? maxWidth : totalWidth, height: height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }

            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

#Preview {
    MeetingView()
        .environmentObject(AppEnvironment())
}
