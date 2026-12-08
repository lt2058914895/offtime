import SwiftUI
import SwiftData
import UserNotifications

@main
struct offtimeApp: App {
    @StateObject private var appEnvironment = AppEnvironment()
    @StateObject private var proAccessService = ProAccessService.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        MeetingCalendarExportService.cleanupExpiredTemporaryFiles()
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
                await appEnvironment.synchronizeCalendarSchedules()
                await proAccessService.load()
                await appEnvironment.synchronizeReminders(
                    isProUnlocked: proAccessService.isUnlocked
                )
            }
            .onChange(of: proAccessService.isUnlocked) { _, isUnlocked in
                Task {
                    await appEnvironment.synchronizeReminders(isProUnlocked: isUnlocked)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    Task {
                        await proAccessService.refreshEntitlements()
                        await appEnvironment.synchronizeCalendarSchedules()
                        await appEnvironment.synchronizeReminders(
                            isProUnlocked: proAccessService.isUnlocked
                        )
                    }
                case .background:
                    // 进入后台前补一次发布：改城市时那次刷新请求若被系统合并/丢弃，
                    // 用户回到桌面就看不到新城市；这里在有变化时再要一次刷新。
                    // 内容没变化时 publish 内部会直接跳过，不会白耗刷新配额。
                    appEnvironment.publishWidgetSnapshot()
                default:
                    break
                }
            }
        }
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
    @State private var selectedTab: AppTab = .clock
    @ObservedObject private var notificationNavigation = NotificationNavigationCenter.shared

    var body: some View {
        TabView(selection: $selectedTab) {
            ClockListView(activeTab: $selectedTab)
                .tabItem {
                    Image(systemName: "clock")
                    Text(String(localized: "tab.clock"))
                }
                .tag(AppTab.clock)

            ConverterView()
                .tabItem {
                    Image(systemName: "repeat")
                    Text(String(localized: "tab.converter"))
                }
                .tag(AppTab.converter)

            MeetingView(isTabRoot: true)
                .tabItem {
                    Image(systemName: "calendar.badge.clock")
                    Text(String(localized: "tab.meeting"))
                }
                .tag(AppTab.meeting)

            SettingsView()
                .tabItem {
                    Image(systemName: "gear")
                    Text(String(localized: "tab.settings"))
                }
                .tag(AppTab.settings)
        }
        .modifier(SidebarAdaptableTabStyle())
        .onAppear {
            appEnvironment.loadSettings()
            routeMeetingNotificationIfNeeded()
        }
        .onChange(of: notificationNavigation.pendingMeetingID) { _, _ in
            routeMeetingNotificationIfNeeded()
        }
    }

    private func routeMeetingNotificationIfNeeded() {
        guard notificationNavigation.pendingMeetingID != nil else { return }
        selectedTab = .meeting
    }
}

/// iOS 18+ iPad 侧边栏 Tab 样式，iOS 17 使用默认样式
struct SidebarAdaptableTabStyle: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), horizontalSizeClass == .regular {
            content.tabViewStyle(.sidebarAdaptable)
        } else {
            content
        }
    }
}

#Preview {
    MainTabView()
        .environmentObject(AppEnvironment())
        .environmentObject(ProAccessService())
        .modelContainer(for: CityModel.self, inMemory: true)
}
