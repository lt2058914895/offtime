import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct ClockListView: View {
    @StateObject private var viewModel = ClockListViewModel()
    @EnvironmentObject private var appEnvironment: AppEnvironment
    @EnvironmentObject private var cityDataCoordinator: CityDataCoordinator
    @EnvironmentObject private var meetingParticipantGroupCoordinator:
        MeetingParticipantGroupCoordinator
    @Environment(\.scenePhase) private var scenePhase
    /// 当前选中的 Tab（由 MainTabView 传入），用于「仅时钟 Tab 才运行 Timer」
    @Binding var activeTab: AppTab
    @State private var path = NavigationPath()
    @State private var isShowingDeleteConfirm = false
    @State private var cityToDelete: CityRecordSnapshot?
    /// 我们自己的编辑模式开关(单一数据源)。List 的原生 editMode 通过 .constant 只读传入，
    /// 避免 SwiftUI 通过双向绑定回写状态引起渲染循环 / 挂死。
    @State private var isEditing = false
    @State private var isShowingBatchDeleteConfirm = false
    /// iPad 网格拖放排序状态。
    @State private var draggingCityID: UUID?
    @State private var dropTargetCityID: UUID?
    /// 长按城市「分享时间」要分享的文案（非空时弹出 ShareSheet）
    @State private var shareItem: ShareTextItem?

    /// 本地时间时区：作为所有城市比较的时间基准。
    private var localTimezoneId: String {
        appEnvironment.settings.currentLocation.timezoneId
    }

    private var localCityName: String? {
        appEnvironment.settings.currentLocation.cityNames?.name
    }

    private var localCityEn: String? {
        appEnvironment.settings.currentLocation.cityNames?.en
    }

    /// 所有城市记录都展示；同城记录拥有各自的 UUID、称呼与作息。
    private var visibleCities: [CityRecordSnapshot] {
        viewModel.visibleCities(from: cityDataCoordinator.cities)
    }

    private var visibleCityIDs: Set<UUID> {
        Set(visibleCities.map(\.id))
    }

    private var allVisibleSelected: Bool {
        !visibleCities.isEmpty && viewModel.selectedCityIds == visibleCityIDs
    }

    private var selectedCitiesForDeletion: [CityRecordSnapshot] {
        visibleCities.filter { viewModel.selectedCityIds.contains($0.id) }
    }

    private var batchDeleteMessage: String {
        if selectedCitiesForDeletion.count == 1,
           let city = selectedCitiesForDeletion.first {
            return deleteMessage(for: city)
        }
        let names = selectedCitiesForDeletion.map {
            CityDisplay.primaryName(
                cityName: $0.cityName,
                cityEn: $0.cityEn,
                customName: $0.customName
            )
        }
        let previewNames = Array(names.prefix(5))
        let preview = ListFormatter.localizedString(byJoining: previewNames)
            + (names.count > previewNames.count ? "…" : "")
        return String(
            format: String(localized: "clock.confirm.delete.selected.message"),
            selectedCitiesForDeletion.count,
            preview
        )
    }

    /// Timer 只在「App 在前台」且「当前是时钟 Tab」时运行：
    /// 切到设置 Tab 或进后台时暂停，省掉每秒无用的时区重算，防发热省电。
    private var shouldRunTimer: Bool {
        scenePhase == .active && activeTab == .clock
    }

    /// 根据 shouldRunTimer 启停 Timer
    private func updateTimer() {
        if shouldRunTimer {
            appEnvironment.startMinuteClock()
        } else {
            appEnvironment.stopMinuteClock()
        }
    }
    
    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                AppAdaptiveWidth { widthClass in
                    if widthClass.isRegularOrWide {
                        ipadLayout
                    } else {
                        iphoneLayout
                    }
                }
                
                if visibleCities.isEmpty && cityDataCoordinator.viewState == .idle {
                    EmptyStateView()
                }
                
                if cityDataCoordinator.viewState == .loading {
                    LoadingView()
                }

                if case .failure = cityDataCoordinator.viewState {
                    ContentUnavailableView {
                        Label(
                            String(localized: "clock.load.failed.title"),
                            systemImage: "exclamationmark.triangle"
                        )
                    } description: {
                        Text(
                            cityDataCoordinator.errorMessage
                                ?? String(localized: "db.read.failed.restart")
                        )
                    } actions: {
                        Button(String(localized: "common.retry")) {
                            Task {
                                await cityDataCoordinator.refresh()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .background(Color(.systemBackground))
                }
            }
            .navigationTitle(String(localized: "clock.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                AppToolbarItem(placement: .navigationBarLeading) {
                    if !visibleCities.isEmpty {
                        AppNavigationTextButton(
                            title: isEditing
                                ? String(localized: "common.done")
                                : String(localized: "clock.manage"),
                            action: toggleEditMode
                        )
                    }
                }
                AppToolbarItem(placement: .navigationBarTrailing) {
                    AppNavigationIconButton(
                        systemImage: "plus",
                        accessibilityLabel: String(localized: "accessibility.add.city"),
                        font: .body,
                        accessibilityIdentifier: "clock.addCity"
                    ) {
                        path.append(AppRoute.cityPicker)
                    }
                }
            }
            .navigationDestination(for: AppRoute.self) { route in
                switch route {
                case .cityPicker:
                    CityPickerView(onCitySelected: { city in
                        Task {
                            do {
                                try await cityDataCoordinator.addCity(
                                    cityName: city.cityName,
                                    cityEn: city.cityEn,
                                    timezoneId: city.timezoneId,
                                    country: city.country
                                )
                                Haptics.success()
                                path.removeLast()
                            } catch {
                                viewModel.errorMessage = String(localized: "clock.add.failed")
                                Haptics.error()
                            }
                        }
                    })
                case .contactPage:
                    ContactView()
                case .citySelector:
                    EmptyView()
                case .icloudSync:
                    EmptyView()
                case .cityDetail(let cityId):
                    if let snapshot = visibleCities.first(where: { $0.id == cityId }) {
                        CityDetailView(city: snapshot.makeModel())
                    } else {
                        EmptyView()
                    }
                case .reminderList:
                    EmptyView()
                case .addWidgetGuide:
                    EmptyView()
                case .customTheme:
                    EmptyView()
                case .reminderSound:
                    EmptyView()
                case .localWorkHours:
                    EmptyView()
                }
            }
            .toast(message: $viewModel.errorMessage)
            .toast(message: $viewModel.toastMessage)
            .onReceive(appEnvironment.$currentDate) { newValue in
                viewModel.currentDate = newValue
            }
            .onChange(of: appEnvironment.settings.use24Hour) { _, newValue in
                viewModel.use24Hour = newValue
            }
            .onChange(of: visibleCities.map(\.id)) { _, visibleIDs in
                viewModel.selectedCityIds.formIntersection(Set(visibleIDs))
                if visibleIDs.isEmpty && isEditing {
                    withAnimation {
                        isEditing = false
                    }
                    viewModel.clearSelection()
                }
            }
            .onAppear {
                // 兜底：首次显示时按当前状态校正 Timer（onChange 首次不触发）
                updateTimer()
            }
            .task {
                async let cityLoad: Void = cityDataCoordinator.loadIfNeeded()
                async let groupLoad: Void = loadParticipantGroupsIfNeeded()
                _ = await (cityLoad, groupLoad)
            }
            .onChange(of: shouldRunTimer) {
                // Timer 仅在「前台 + 时钟 Tab」运行：切到其它 Tab 或进后台时暂停，
                // 回到时钟 Tab 或前台时恢复，详情页复用同一个全局时钟。
                updateTimer()
            }
            .alert(String(localized: "clock.confirm.delete"), isPresented: $isShowingDeleteConfirm) {
                Button(String(localized: "common.cancel"), role: .cancel) {}
                Button(String(localized: "common.delete"), role: .destructive) {
                    if let city = cityToDelete {
                        Task {
                            do {
                                let needsUpdateGroupCount = groupsNeedingUpdateCount(
                                    for: [city.id]
                                )
                                try await cityDataCoordinator.deleteCity(id: city.id)
                                Haptics.medium()
                                await cleanupReminders(for: [city.id])
                                showGroupNeedsUpdateToastIfNeeded(
                                    groupCount: needsUpdateGroupCount
                                )
                            } catch {
                                viewModel.errorMessage = String(localized: "clock.delete.failed")
                                Haptics.error()
                            }
                        }
                    }
                }
            } message: {
                Text(deleteMessage(for: cityToDelete))
            }
            .alert(String(localized: "clock.confirm.delete"), isPresented: $isShowingBatchDeleteConfirm) {
                Button(String(localized: "common.cancel"), role: .cancel) {}
                Button(String(localized: "common.delete"), role: .destructive) {
                    let ids = Array(viewModel.selectedCityIds)
                    Task {
                        do {
                            let needsUpdateGroupCount = groupsNeedingUpdateCount(
                                for: ids
                            )
                            try await cityDataCoordinator.deleteCities(ids: ids)
                            viewModel.clearSelection()
                            Haptics.medium()
                            await cleanupReminders(for: ids)
                            showGroupNeedsUpdateToastIfNeeded(
                                groupCount: needsUpdateGroupCount
                            )
                        } catch {
                            viewModel.errorMessage = String(localized: "clock.delete.failed")
                            Haptics.error()
                        }
                    }
                }
            } message: {
                Text(batchDeleteMessage)
            }
            .sheet(item: $shareItem) { item in
                ShareSheet(text: item.text)
            }
        }
    }
    
    // MARK: - 管理模式顶部操作栏（全选 / 删除）
    private var editActionBar: some View {
        HStack(spacing: 12) {
            Button {
                if allVisibleSelected {
                    viewModel.clearSelection()
                } else {
                    viewModel.selectCities(ids: visibleCities.map(\.id))
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: allVisibleSelected ? "checkmark.circle.fill" : "circle")
                    Text(String(localized: "clock.select.all"))
                }
            }
            Spacer()
            Button {
                isShowingBatchDeleteConfirm = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "trash")
                    Text(String(localized: "common.delete"))
                    if !viewModel.selectedCityIds.isEmpty {
                        Text("(\(viewModel.selectedCityIds.count))")
                    }
                }
                .font(.body)
                .fontWeight(.medium)
                .foregroundColor(viewModel.selectedCityIds.isEmpty ? .secondary : .red)
            }
            .disabled(viewModel.selectedCityIds.isEmpty)
        }
        .font(.body)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.systemBackground))
    }
    
    // MARK: - 管理模式拖动排序提示
    private var reorderHintBar: some View {
        HStack(spacing: 2) {
            Text(String(localized: "clock.reorder.hint.prefix"))
                .font(.caption2)
            Image(systemName: "line.3.horizontal")
                .font(.caption2.weight(.medium))
            Text(String(localized: "clock.reorder.hint.suffix"))
                .font(.caption2)
        }
        .foregroundColor(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.systemGroupedBackground))
    }

    private var ipadReorderHintBar: some View {
        HStack(spacing: 5) {
            Image(systemName: "line.3.horizontal")
                .font(.caption2.weight(.medium))
            Text(String(localized: "clock.reorder.hint.ipad"))
                .font(.caption2)
        }
        .foregroundColor(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.systemGroupedBackground))
    }
    
    // MARK: - iPhone 布局（单列列表）
    private var iphoneLayout: some View {
        VStack(spacing: 0) {
            if isEditing {
                editActionBar
                Divider()
                reorderHintBar
            }
            List {
                if isEditing {
                    ForEach(visibleCities) { city in
                        clockListCell(city)
                    }
                    .onMove(perform: move)
                } else {
                    ForEach(visibleCities) { city in
                        clockListCell(city)
                    }
                }
            }
            .listStyle(.insetGrouped)
            // 只读 .constant：让 List 的 .onMove 手柄照常显示，但禁止 SwiftUI 回写 editMode，
            // 否则会在我们更新选中状态 / 自定义布局时触发渲染循环挂死。
            .environment(\.editMode, .constant(isEditing ? .active : .inactive))
        }
    }

    private func clockListCell(_ city: CityRecordSnapshot) -> some View {
        ClockListCell(
            city: city,
            time: viewModel.getLocalTime(city: city),
            date: viewModel.getLocalDate(city: city),
            weekday: viewModel.getLocalWeekday(city: city),
            timeDifference: viewModel.getTimeDifference(city: city, localTimezoneId: localTimezoneId),
            isDaytime: viewModel.isDaytime(city: city),
            dstStatus: viewModel.getDSTStatus(city: city),
            countryCode: viewModel.countryCode(for: city),
            workingHoursOverlap: viewModel.getWorkingHoursOverlap(
                city: city,
                localTimezoneId: localTimezoneId,
                localWorkHours: appEnvironment.settings.localWorkHours,
                localWorkdays: appEnvironment.settings.localWorkdays
            ),
            localTimezoneId: localTimezoneId,
            localCityName: localCityName,
            localCityEn: localCityEn,
            isEditMode: isEditing,
            isSelected: viewModel.selectedCityIds.contains(city.id),
            onToggleSelection: {
                viewModel.toggleSelection(id: city.id)
            },
            onCopy: {
                let text = viewModel.copyTimeText(city: city)
                UIPasteboard.general.string = text
            },
            onShare: {
                shareItem = ShareTextItem(text: viewModel.copyTimeText(city: city))
            },
            onDelete: {
                cityToDelete = city
                isShowingDeleteConfirm = true
            },
            onTap: {
                path.append(AppRoute.cityDetail(city.id))
            }
        )
        .listRowBackground(Color(.secondarySystemGroupedBackground))
    }

    // MARK: - 常规宽度布局（自适应多列网格）
    private var ipadLayout: some View {
        VStack(spacing: 0) {
            if isEditing {
                editActionBar
                    .appCentered(
                        maxWidth: AppPageWidth.content,
                        iphoneMaxWidth: 1040
                    )
                Divider()
                ipadReorderHintBar
                    .appCentered(
                        maxWidth: AppPageWidth.content,
                        iphoneMaxWidth: 1040
                    )
            }
            ScrollView {
                LazyVGrid(columns: [
                    GridItem(.adaptive(minimum: 340, maximum: 500), spacing: 16)
                ], spacing: 16) {
                    ForEach(visibleCities) { city in
                       ClockGridCell(
                           city: city,
                           time: viewModel.getLocalTime(city: city),
                           date: viewModel.getLocalDate(city: city),
                           weekday: viewModel.getLocalWeekday(city: city),
                           timeDifference: viewModel.getTimeDifference(city: city, localTimezoneId: localTimezoneId),
                           isDaytime: viewModel.isDaytime(city: city),
                           dstStatus: viewModel.getDSTStatus(city: city),
                            countryCode: viewModel.countryCode(for: city),
                        workingHoursOverlap: viewModel.getWorkingHoursOverlap(
                            city: city,
                            localTimezoneId: localTimezoneId,
                            localWorkHours: appEnvironment.settings.localWorkHours,
                            localWorkdays: appEnvironment.settings.localWorkdays
                        ),
                        localTimezoneId: localTimezoneId,
                        localCityName: localCityName,
                        localCityEn: localCityEn,
                        isEditMode: isEditing,
                        isSelected: viewModel.selectedCityIds.contains(city.id),
                        isDropTarget: dropTargetCityID == city.id,
                            onToggleSelection: {
                                viewModel.toggleSelection(id: city.id)
                            },
                            onCopy: {
                                let text = viewModel.copyTimeText(city: city)
                                UIPasteboard.general.string = text
                            },
                            onShare: {
                                shareItem = ShareTextItem(text: viewModel.copyTimeText(city: city))
                            },
                            onDelete: {
                                cityToDelete = city
                                isShowingDeleteConfirm = true
                            },
                            onTap: {
                                path.append(AppRoute.cityDetail(city.id))
                            }
                        )
                        .modifier(
                            ClockGridCellReorderModifier(
                                isEnabled: isEditing,
                                city: city,
                                draggingCityID: $draggingCityID,
                                dropTargetCityID: $dropTargetCityID,
                                onMove: moveCity
                            )
                        )
                    }
                }
                .padding(.vertical, 8)
                .appCentered(
                    maxWidth: AppPageWidth.content,
                    iphoneMaxWidth: 1040,
                    horizontalPadding: 16
                )
            }
            .background(Color(.systemGroupedBackground))
        }
    }
    
    private func move(from source: IndexSet, to destination: Int) {
        var reordered = visibleCities
        reordered.move(fromOffsets: source, toOffset: destination)
        persistReorder(reordered)
    }

    /// iPad 网格拖放：把来源城市移动到目标城市所在的顺序位置。
    private func moveCity(_ sourceID: UUID, onto targetID: UUID) {
        guard sourceID != targetID,
              let sourceIndex = visibleCities.firstIndex(where: { $0.id == sourceID }),
              let targetIndex = visibleCities.firstIndex(where: { $0.id == targetID }) else {
            return
        }

        var reordered = visibleCities
        let movedCity = reordered.remove(at: sourceIndex)
        reordered.insert(movedCity, at: min(targetIndex, reordered.count))
        persistReorder(reordered)
    }

    private func deleteMessage(for city: CityRecordSnapshot?) -> String {
        guard let city else {
            return String(localized: "clock.confirm.delete.message.generic")
        }
        let name = CityDisplay.primaryName(
            cityName: city.cityName,
            cityEn: city.cityEn,
            customName: city.customName
        )
        return String(format: String(localized: "clock.confirm.delete.message"), name)
    }

    private func persistReorder(_ visible: [CityRecordSnapshot]) {
        let orderedIDs = visible.map(\.id)
        Task {
            do {
                try await cityDataCoordinator.reorderCities(orderedIDs: orderedIDs)
                Haptics.light()
            } catch {
                viewModel.errorMessage = String(localized: "clock.reorder.failed")
            }
        }
    }

    private func cleanupReminders(for cityIDs: [UUID]) async {
        guard let modelContainer = appEnvironment.modelContainer else { return }
        let service = CityReminderService(modelContainer: modelContainer)
        try? await service.deleteReminders(cityIDs: cityIDs)
    }

    private func loadParticipantGroupsIfNeeded() async {
        try? await meetingParticipantGroupCoordinator.loadIfNeeded()
    }

    private func groupsNeedingUpdateCount(for cityIDs: [UUID]) -> Int {
        let deletedMemberIDs = Set(
            cityIDs.map {
                MeetingParticipantGroupRules.canonicalMemberID($0.uuidString)
            }
        )
        return meetingParticipantGroupCoordinator.groups.filter { group in
            let canonicalMemberIDs = group.memberIDs.map {
                MeetingParticipantGroupRules.canonicalMemberID($0)
            }
            let referencesDeletedCity = canonicalMemberIDs.contains { memberID in
                memberID != MeetingParticipantGroupRules.localMemberID
                    && deletedMemberIDs.contains(memberID)
            }
            guard referencesDeletedCity else { return false }

            let remainingMemberCount = Set(
                canonicalMemberIDs.filter { memberID in
                    memberID == MeetingParticipantGroupRules.localMemberID
                        || !deletedMemberIDs.contains(memberID)
                }
            ).count
            return remainingMemberCount < MeetingParticipantGroupRules.minimumMemberCount
        }.count
    }

    private func showGroupNeedsUpdateToastIfNeeded(groupCount: Int) {
        guard groupCount > 0 else { return }
        let key = groupCount == 1
            ? "clock.delete.groupsUpdated.one"
            : "clock.delete.groupsUpdated.many"
        let format = String(localized: String.LocalizationValue(key))
        viewModel.toastMessage = groupCount == 1
            ? format
            : String(format: format, groupCount)
    }
    
    /// 切换管理模式；退出时清空勾选，避免残留选中状态
    private func toggleEditMode() {
        let willBeActive = !isEditing
        withAnimation {
            isEditing = willBeActive
        }
        if !willBeActive {
            viewModel.clearSelection()
            draggingCityID = nil
            dropTargetCityID = nil
        }
    }
}

struct ClockListCell: View {
    let city: CityRecordSnapshot
    let time: String
    let date: String
    let weekday: String
    let timeDifference: (offset: String, crossDay: String?)
    let isDaytime: Bool
    let dstStatus: String?
    let countryCode: String
    let workingHoursOverlap: WorkingHoursOverlap
    let localTimezoneId: String
    let localCityName: String?
    let localCityEn: String?
    var isEditMode: Bool = false
    var isSelected: Bool = false
    var onToggleSelection: () -> Void = {}
    let onCopy: () -> Void
    let onShare: () -> Void
    let onDelete: () -> Void
    var onTap: () -> Void = {}

    /// 是否为“本地时间”对应的城市（城市名和时区均匹配才标记“本地”）
    private var isLocal: Bool {
        CityIdentity.isSameCity(
            cityName: city.cityName,
            cityEn: city.cityEn,
            timezoneId: city.timezoneId,
            otherCityName: localCityName,
            otherCityEn: localCityEn,
            otherTimezoneId: localTimezoneId
        )
    }
    
    var body: some View {
        HStack(alignment: .center, spacing: isEditMode ? 12 : 16) {
            // 管理模式下的勾选圆圈：空心圆 / 勾选填充（红色提示删除）
            if isEditMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(isSelected ? .red : .secondary)
                    .frame(width: 24, height: 24)
                    .accessibilityLabel(String(localized: isSelected ? "accessibility.selected" : "accessibility.unselected"))
            }
            
            VStack(alignment: .leading, spacing: 4) {
                ClockCityHeading(
                    city: city,
                    isLocal: isLocal,
                    dstStatus: dstStatus
                )

                if !countryCode.isEmpty {
                    HStack(spacing: 6) {
                        Text(flagEmoji(for: countryCode))
                            .font(.system(size: 13))
                        Text(appCountryName(for: countryCode))
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text("·")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(utcText(for: city.timezoneId))
                            .font(.caption2.weight(.medium))
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                        Text("·")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(String(localized: "clock.time.difference"))
                            .font(.caption2.weight(.medium))
                            .foregroundColor(.secondary)
                        Text(timeDifference.offset)
                            .font(.footnote.weight(.bold))
                            .foregroundColor(timeDifferenceColor)
                            .monospacedDigit()
                    }
                }
                
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    HStack(spacing: 4) {
                        Text(date)
                            .font(.subheadline)
                            .fontWeight(.bold)
                            .foregroundColor(.secondary)
                        if !weekday.isEmpty {
                            Text(weekday)
                                .font(.subheadline)
                                .fontWeight(.bold)
                                .foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    HStack(alignment: .center, spacing: 5) {
                        if let crossDay = timeDifference.crossDay {
                            CrossDayBadge(label: crossDay)
                        }
                        DayNightTimeBadge(
                            time: time,
                            isDaytime: isDaytime,
                            font: .title3.weight(.semibold)
                        )
                    }
                }
                if !isEditMode {
                    WorkingHoursBar(overlap: workingHoursOverlap, localTimezoneId: localTimezoneId)
                }
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture {
            if isEditMode { onToggleSelection() } else { onTap() }
        }
        .contextMenu {
            Button(String(localized: "clock.copy.time")) {
                onCopy()
            }
            Button(String(localized: "clock.share.time")) {
                onShare()
            }
            if isEditMode {
                Button(String(localized: "clock.delete.city"), role: .destructive) {
                    onDelete()
                }
            }
        }
    }

    private var timeDifferenceColor: Color {
        let offset = timeDifference.offset
        if offset == "0h" { return .secondary }
        return offset.hasPrefix("+") ? .green : .red
    }
}

// MARK: - iPad 网格卡片
struct ClockGridCell: View {
    let city: CityRecordSnapshot
    let time: String
    let date: String
    let weekday: String
    let timeDifference: (offset: String, crossDay: String?)
    let isDaytime: Bool
    let dstStatus: String?
    let countryCode: String
    let workingHoursOverlap: WorkingHoursOverlap
    let localTimezoneId: String
    let localCityName: String?
    let localCityEn: String?
    var isEditMode: Bool = false
    var isSelected: Bool = false
    var isDropTarget: Bool = false
    var onToggleSelection: () -> Void = {}
    let onCopy: () -> Void
    let onShare: () -> Void
    let onDelete: () -> Void
    var onTap: () -> Void = {}

    /// 是否为“本地时间”对应的城市（城市名和时区均匹配才标记“本地”）
    private var isLocal: Bool {
        CityIdentity.isSameCity(
            cityName: city.cityName,
            cityEn: city.cityEn,
            timezoneId: city.timezoneId,
            otherCityName: localCityName,
            otherCityEn: localCityEn,
            otherTimezoneId: localTimezoneId
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 顶部：城市名 + 国家信息 + 管理模式勾选圆圈
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    ClockCityHeading(
                        city: city,
                        isLocal: isLocal,
                        dstStatus: dstStatus
                    )
                    if !countryCode.isEmpty {
                        HStack(spacing: 6) {
                            Text(flagEmoji(for: countryCode))
                                .font(.system(size: 13))
                            Text(appCountryName(for: countryCode))
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text(utcText(for: city.timezoneId))
                                .font(.caption2.weight(.medium))
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                            Text(String(localized: "clock.time.difference"))
                                .font(.caption2.weight(.medium))
                                .foregroundColor(.secondary)
                        Text(timeDifference.offset)
                            .font(.footnote.weight(.bold))
                            .foregroundColor(timeDifferenceColor)
                            .monospacedDigit()
                        }
                    }
                }
                Spacer()
                if isEditMode {
                    HStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal")
                            .font(.body.weight(.semibold))
                            .foregroundColor(.secondary)
                            .accessibilityHidden(true)
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundColor(isSelected ? .red : .secondary)
                            .accessibilityLabel(String(localized: isSelected ? "accessibility.selected" : "accessibility.unselected"))
                    }
                }
            }
            
            Divider()
            
            // 中部：昨日/明日 + 时间 + 昼夜图标
            HStack(alignment: .center, spacing: 8) {
                if let crossDay = timeDifference.crossDay {
                    CrossDayBadge(label: crossDay)
                }
                DayNightTimeBadge(
                    time: time,
                    isDaytime: isDaytime,
                    font: .title2.weight(.bold)
                )
            }
            
            // 底部：日期 + 星期
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(date)
                            .font(.subheadline)
                            .fontWeight(.bold)
                            .foregroundColor(.secondary)
                        if !weekday.isEmpty {
                            Text(weekday)
                                .font(.subheadline)
                                .fontWeight(.bold)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                Spacer()
            }
            if !isEditMode {
                WorkingHoursBar(overlap: workingHoursOverlap, localTimezoneId: localTimezoneId)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    isDropTarget ? Color.accentColor : (isSelected ? Color.red : Color.clear),
                    lineWidth: isDropTarget ? 3 : (isSelected ? 2 : 0)
                )
        )
        .shadow(
            color: isDropTarget ? Color.accentColor.opacity(0.18) : .clear,
            radius: isDropTarget ? 8 : 0
        )
        .animation(.easeInOut(duration: 0.15), value: isDropTarget)
        .contentShape(Rectangle())
        .onTapGesture {
            if isEditMode { onToggleSelection() } else { onTap() }
        }
        .contextMenu {
            Button(String(localized: "clock.copy.time")) { onCopy() }
            Button(String(localized: "clock.share.time")) { onShare() }
            if isEditMode {
                Button(String(localized: "clock.delete.city"), role: .destructive) { onDelete() }
            }
        }
    }

    private var timeDifferenceColor: Color {
        let offset = timeDifference.offset
        if offset == "0h" { return .secondary }
        return offset.hasPrefix("+") ? .green : .red
    }
}

private struct ClockCityHeading: View {
    let city: CityRecordSnapshot
    let isLocal: Bool
    let dstStatus: String?

    private var hasCustomName: Bool {
        CityDisplay.normalizedCustomName(city.customName) != nil
    }

    private var primaryName: String {
        CityDisplay.primaryName(
            cityName: city.cityName,
            cityEn: city.cityEn,
            customName: city.customName
        )
    }

    private var secondaryName: String? {
        CityDisplay.secondaryName(
            cityName: city.cityName,
            cityEn: city.cityEn,
            customName: city.customName
        )
    }

    var body: some View {
        if hasCustomName {
            VStack(alignment: .leading, spacing: 3) {
                primaryTitle
                secondaryAndBadges
            }
        } else {
            HStack(spacing: 4) {
                primaryTitle
                if let secondaryName {
                    secondaryTitle(secondaryName)
                }
                badges
            }
        }
    }

    private var primaryTitle: some View {
        Text(primaryName)
            .font(.body)
            .fontWeight(.semibold)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
    }

    private var secondaryAndBadges: some View {
        HStack(spacing: 4) {
            if let secondaryName {
                secondaryTitle(secondaryName)
            }
            badges
        }
    }

    private func secondaryTitle(_ name: String) -> some View {
        Text(name)
            .font(.caption)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var badges: some View {
        if isLocal {
            Text(String(localized: "meeting.local.badge"))
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Color.accentColor.opacity(0.15))
                .cornerRadius(4)
                .fixedSize()
        }
        if let dstStatus {
            Text(dstStatus)
                .font(.caption2)
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .background(Color.blue.opacity(0.15))
                .foregroundColor(.blue)
                .cornerRadius(3)
                .fixedSize()
        }
    }
}

private struct ClockGridCellReorderModifier: ViewModifier {
    let isEnabled: Bool
    let city: CityRecordSnapshot
    @Binding var draggingCityID: UUID?
    @Binding var dropTargetCityID: UUID?
    let onMove: (UUID, UUID) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content
                .onDrag {
                    draggingCityID = city.id
                    return NSItemProvider(object: city.id.uuidString as NSString)
                }
                .onDrop(
                    of: [.text],
                    isTargeted: Binding(
                        get: { dropTargetCityID == city.id },
                        set: { isTargeted in
                            if isTargeted {
                                dropTargetCityID = city.id
                            } else if dropTargetCityID == city.id {
                                dropTargetCityID = nil
                            }
                        }
                    )
                ) { _ in
                    let sourceID = draggingCityID
                    draggingCityID = nil
                    dropTargetCityID = nil
                    guard let sourceID, sourceID != city.id else { return false }
                    onMove(sourceID, city.id)
                    return true
                }
        } else {
            content
        }
    }
}

/// 用于 `.sheet(item:)` 的分享文案包装（String 非 Identifiable）
struct ShareTextItem: Identifiable {
    let id = UUID()
    let text: String
}

struct EmptyStateView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "globe")
                .font(.system(size: 64))
                .foregroundColor(.secondary)
            
            Text(String(localized: "clock.empty.title"))
                .font(.title)
                .foregroundColor(.secondary)
            
            Text(String(localized: "clock.empty.subtitle"))
                .font(.body)
                .foregroundColor(.secondary)
        }
        .padding()
    }
}

struct LoadingView: View {
    var body: some View {
        VStack {
            ProgressView()
                .scaleEffect(1.5)
            Text(String(localized: "common.loading"))
                .font(.body)
                .foregroundColor(.secondary)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .opacity(0.8)
    }
}

// MARK: - 时钟卡片辅助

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

struct DayNightTimeBadge: View {
    let time: String
    let isDaytime: Bool
    let font: Font

    var body: some View {
        Text(time)
            .font(font)
            .monospacedDigit()
            .foregroundColor(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                isDaytime
                ? Color(red: 110 / 255.0, green: 168 / 255.0, blue: 220 / 255.0)
                : Color(red: 23 / 255.0, green: 55 / 255.0, blue: 94 / 255.0)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel(String(localized: isDaytime ? "accessibility.daytime" : "accessibility.nighttime"))
    }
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

#Preview {
    ClockListView(activeTab: .constant(.clock))
        .environmentObject(AppEnvironment())
        .environmentObject(CityDataCoordinator())
        .environmentObject(MeetingParticipantGroupCoordinator())
}
