import SwiftUI
import SwiftData
import UserNotifications
import UIKit

@main
struct offtimeApp: App {
    @StateObject private var appEnvironment = AppEnvironment()
    @StateObject private var proAccessService = ProAccessService.shared
    @StateObject private var meetingAvoidanceService = MeetingAvoidanceService.shared
    @StateObject private var cityDataCoordinator = CityDataCoordinator()
    @StateObject private var meetingParticipantGroupCoordinator =
        MeetingParticipantGroupCoordinator()
    @StateObject private var cloudSyncStatusService =
        CloudSyncStatusService.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var isRunningPostOnboardingSync = false
    @State private var cloudChangeReconciliationTask: Task<Void, Never>?

    init() {
        UNUserNotificationCenter.current().delegate = ReminderNotificationDelegate.shared
        // iOS 17 起 SwiftUI 的 .tint 不再控制分段控件选中段填充色，
        // 改为通过外观代理统一设置为应用主题色（蓝色）。
        UISegmentedControl.appearance().selectedSegmentTintColor = UIColor(Color.accentColor)
        UISegmentedControl.appearance().setTitleTextAttributes(
            [.foregroundColor: UIColor.white],
            for: .selected
        )
    }
    
    var body: some Scene {
        WindowGroup {
            Group {
                if appEnvironment.isUsingEphemeralStore {
                    StorageUnavailableView(
                        message: String(localized: "storage.ephemeral.message")
                    )
                } else if let modelContainer = appEnvironment.modelContainer {
                    Group {
                        if appEnvironment.onboardingCompleted {
                            MainTabView()
                        } else {
                            OnboardingView()
                        }
                    }
                    .modelContainer(modelContainer)
                } else {
                    StorageUnavailableView()
                }
            }
            .environmentObject(appEnvironment)
            .environmentObject(proAccessService)
            .environmentObject(meetingAvoidanceService)
            .environmentObject(cityDataCoordinator)
            .environmentObject(meetingParticipantGroupCoordinator)
            .environmentObject(cloudSyncStatusService)
            .preferredColorScheme(appEnvironment.colorScheme)
            .toast(message: Binding(
                get: { appEnvironment.reminderSyncMessage },
                set: { appEnvironment.reminderSyncMessage = $0 }
            ))
            .alert(
                String(localized: "storage.recovered.title"),
                isPresented: Binding(
                    get: { appEnvironment.storageRecoveryMessage != nil },
                    set: { if !$0 { appEnvironment.storageRecoveryMessage = nil } }
                )
            ) {
                Button(String(localized: "common.ok")) {
                    appEnvironment.storageRecoveryMessage = nil
                }
            } message: {
                Text(appEnvironment.storageRecoveryMessage ?? "")
            }
            .task {
                appEnvironment.setup()
                cityDataCoordinator.configure(repository: appEnvironment.cityRepository)
                meetingParticipantGroupCoordinator.configure(
                    repository: appEnvironment.meetingParticipantGroupRepository
                )
                appEnvironment.citySnapshotProvider =
                    cityDataCoordinator.makeSnapshotProvider()
                cityDataCoordinator.onCommitted = { snapshots in
                    appEnvironment.citiesRevision += 1
                    appEnvironment.publishWidgetSnapshot(snapshots: snapshots)
                    try? await meetingParticipantGroupCoordinator.refresh()
                }
                await cityDataCoordinator.loadIfNeeded()
                try? await meetingParticipantGroupCoordinator.loadIfNeeded()
                appEnvironment.publishWidgetSnapshot(snapshots: cityDataCoordinator.cities)
                Task.detached(priority: .utility) {
                    MeetingCalendarExportService.cleanupExpiredTemporaryFiles()
                }
                Task(priority: .utility) {
                    await synchronizeRuntimeStateIfReady()
                }
            }
            .onChange(of: appEnvironment.onboardingCompleted) { _, isCompleted in
                guard isCompleted else { return }
                Task {
                    await synchronizeRuntimeStateIfReady()
                }
            }
            .onChange(of: proAccessService.isUnlocked) { _, isUnlocked in
                guard appEnvironment.onboardingCompleted else { return }
                Task {
                    await appEnvironment.synchronizeReminders(isProUnlocked: isUnlocked)
                }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)
            ) { _ in
                appEnvironment.handleSystemClockChange()
            }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: UIApplication.significantTimeChangeNotification
                )
            ) { _ in
                appEnvironment.handleSystemClockChange()
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    appEnvironment.reconcileSystemClockOnActivation()
                    guard appEnvironment.onboardingCompleted else { break }
                    Task {
                        await proAccessService.refreshEntitlements()
                        await appEnvironment.synchronizeCloudData()
                        await refreshCloudBackedData()
                    }
                case .background:
                    // 进入后台前补一次发布：改城市时那次刷新请求若被系统合并/丢弃，
                    // 用户回到桌面就看不到新城市；这里在有变化时再要一次刷新。
                    // 内容没变化时 publish 内部会直接跳过，不会白耗刷新配额。
                    if appEnvironment.onboardingCompleted {
                        appEnvironment.publishWidgetSnapshot()
                    }
                default:
                    break
                }
            }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: .cloudDataDidChange
                )
            ) { _ in
                scheduleCloudDataReconciliation()
            }
        }
    }

    @MainActor
    private func synchronizeRuntimeStateIfReady() async {
        guard appEnvironment.onboardingCompleted,
              !appEnvironment.isUsingEphemeralStore,
              appEnvironment.modelContainer != nil,
              !isRunningPostOnboardingSync else {
            return
        }

        isRunningPostOnboardingSync = true
        defer { isRunningPostOnboardingSync = false }

        await appEnvironment.migrateLegacySettingsIfNeeded(
            snapshots: cityDataCoordinator.cities
        )
        appEnvironment.loadSettings()
        await appEnvironment.synchronizeLiveActivities()
        await proAccessService.prepareRuntimeEntitlements()
        await appEnvironment.synchronizeReminders(
            isProUnlocked: proAccessService.isUnlocked
        )
    }

    private func scheduleCloudDataReconciliation() {
        cloudChangeReconciliationTask?.cancel()
        cloudChangeReconciliationTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(600))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await refreshCloudBackedData()
        }
    }

    private func refreshCloudBackedData() async {
        guard appEnvironment.onboardingCompleted,
              appEnvironment.modelContainer != nil,
              cityDataCoordinator.isConfigured else {
            return
        }
        await cityDataCoordinator.refresh()
        appEnvironment.citiesRevision += 1
        try? await meetingParticipantGroupCoordinator.refresh()
        appEnvironment.publishWidgetSnapshot(
            snapshots: cityDataCoordinator.cities
        )
        _ = await appEnvironment.synchronizeReminders(
            isProUnlocked: proAccessService.isUnlocked
        )
        await appEnvironment.synchronizeLiveActivities()
    }
}

private struct StorageUnavailableView: View {
    var message: String = String(localized: "storage.unavailable.message")

    var body: some View {
        ContentUnavailableView {
            Label(
                String(localized: "storage.unavailable.title"),
                systemImage: "exclamationmark.triangle.fill"
            )
        } description: {
            Text(message)
        }
    }
}

struct MainTabView: View {
    @EnvironmentObject private var appEnvironment: AppEnvironment
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @StateObject private var tabRouter = AppTabRouter()
    @StateObject private var actionSheetPresenter = AppActionSheetPresenter()
    @ObservedObject private var notificationNavigation = NotificationNavigationCenter.shared

    /// iPhone 无论横竖屏都保留 TabView；iPad/Mac 只有在具备常规宽度时才使用分栏，
    /// 这样 Slide Over、窄分屏不会把侧边栏和详情同时挤进小窗口。
    private var usesSplitLayout: Bool {
        let idiom = UIDevice.current.userInterfaceIdiom
        let supportsSplitLayout = idiom == .pad || idiom == .mac
        return supportsSplitLayout && horizontalSizeClass == .regular
    }

    private var selectedTab: Binding<AppTab> {
        Binding(
            get: { tabRouter.selection },
            set: { tabRouter.selection = $0 }
        )
    }

    var body: some View {
        Group {
            if usesSplitLayout {
                splitLayout
            } else {
                iPhoneLayout
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .environmentObject(actionSheetPresenter)
        .overlay {
            if let configuration = actionSheetPresenter.configuration {
                AppActionSheetOverlay(
                    configuration: configuration,
                    onDismiss: actionSheetPresenter.dismiss
                )
                .transition(.opacity)
                .zIndex(1_000)
            }
        }
        .onAppear {
            appEnvironment.loadSettings()
            routeMeetingNotificationIfNeeded()
        }
        .onChange(of: notificationNavigation.pendingMeetingID) { _, _ in
            routeMeetingNotificationIfNeeded()
        }
    }

    private var iPhoneLayout: some View {
        TabView(selection: selectedTab) {
            ClockListView(activeTab: selectedTab)
            .tabItem {
                Label(String(localized: "tab.clock"), systemImage: "clock.fill")
                    .accessibilityIdentifier("mainTab.clock")
            }
            .tag(AppTab.clock)

            ConverterView()
            .tabItem {
                Label(String(localized: "tab.converter"), systemImage: "arrow.triangle.2.circlepath")
                    .accessibilityIdentifier("mainTab.converter")
            }
            .tag(AppTab.converter)

            MeetingView(isTabRoot: true, tabSelection: selectedTab)
            .tabItem {
                Label(String(localized: "tab.meeting"), systemImage: "calendar.badge.clock")
                    .accessibilityIdentifier("mainTab.meeting")
            }
            .tag(AppTab.meeting)

            SettingsView()
            .tabItem {
                Label(String(localized: "tab.settings"), systemImage: "gearshape.fill")
                    .accessibilityIdentifier("mainTab.settings")
            }
            .tag(AppTab.settings)
        }
        .tint(Color.accentColor)
    }

    private var splitLayout: some View {
        NavigationSplitView {
            List {
                sidebarButton(
                    tab: .clock,
                    title: String(localized: "tab.clock"),
                    systemImage: "clock.fill"
                )
                sidebarButton(
                    tab: .converter,
                    title: String(localized: "tab.converter"),
                    systemImage: "arrow.triangle.2.circlepath"
                )
                sidebarButton(
                    tab: .meeting,
                    title: String(localized: "tab.meeting"),
                    systemImage: "calendar.badge.clock"
                )
                sidebarButton(
                    tab: .settings,
                    title: String(localized: "tab.settings"),
                    systemImage: "gearshape.fill"
                )
            }
            .navigationTitle(AppDisplay.name)
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 280)
            .tint(Color.accentColor)
        } detail: {
            switch tabRouter.selection {
            case .clock:
                ClockListView(activeTab: selectedTab)
            case .converter:
                ConverterView()
            case .meeting:
                MeetingView(isTabRoot: true, tabSelection: selectedTab)
            case .settings:
                SettingsView()
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    private func sidebarButton(tab: AppTab, title: String, systemImage: String) -> some View {
        let isSelected = tabRouter.selection == tab
        return Button {
            guard tabRouter.selection != tab else { return }
            Haptics.selection()
            tabRouter.selection = tab
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(title)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                Spacer()
            }
        }
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.1) : Color.clear)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func routeMeetingNotificationIfNeeded() {
        guard notificationNavigation.pendingMeetingID != nil else { return }
        tabRouter.selection = .meeting
    }
}

#Preview {
    MainTabView()
        .environmentObject(AppEnvironment())
        .environmentObject(ProAccessService())
        .environmentObject(MeetingAvoidanceService.shared)
        .environmentObject(CityDataCoordinator())
        .environmentObject(MeetingParticipantGroupCoordinator())
        .environmentObject(CloudSyncStatusService())
        .modelContainer(for: CityModel.self, inMemory: true)
}
