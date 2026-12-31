import SwiftUI
import Combine
import UIKit

struct SettingsView: View {
    @StateObject private var viewModel = SettingsViewModel()
    @EnvironmentObject private var appEnvironment: AppEnvironment
    @EnvironmentObject private var proAccessService: ProAccessService
    @EnvironmentObject private var actionSheetPresenter: AppActionSheetPresenter
    @EnvironmentObject private var cloudSyncStatus: CloudSyncStatusService
    @State private var path = NavigationPath()
    @State private var showProPaywall = false
    @AppStorage("settings_defaultReminderSound") private var defaultReminderSoundRaw =
        ReminderSound.system.rawValue

    /// App Store 真实 ID（由用户提供），用于「分享 App」的分享链接与评分跳转
    private let appStoreID = "6794565774"
    private var appStoreURL: URL { URL(string: "https://apps.apple.com/app/id\(appStoreID)")! }

    /// App Store 写评论页 URL：itms-apps scheme 会直接拉起 App Store app 的写评论界面
    private var writeReviewURL: URL {
        URL(string: "itms-apps://itunes.apple.com/app/id\(appStoreID)?action=write-review")!
    }

    /// 分享 App 的正文：本地化 App 显示名 + 推荐文案 + 下载链接。
    /// 用纯文本而非 URL：apps.apple.com 链接的 OG 元数据是站点级通用模板（"Today - App Store"），
    /// 无论 ShareLink(item: URL) 还是 UIActivityViewController(items: [url]) 都会被渠道抓成该通用文案；
    /// 纯文本不走 OG 抓取，文案完全可控，链接在文本中仍可点击。
    private var shareAppMessage: String {
        "\(AppDisplay.name) — \(String(localized: "share.app.body"))\n\(appStoreURL.absoluteString)"
    }

    /// 版本号：读 CFBundleShortVersionString，如 "1.0"
    private var versionText: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private var proSectionContent: some View {
        Button {
            showProPaywall = true
        } label: {
            ProEntryCard(
                title: proAccessService.displayTitle,
                actionText: String(localized: "pro.entry.action"),
                statusText: String(localized: "pro.status.unlocked"),
                isUnlocked: proAccessService.isUnlocked
            )
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
    }

    private var defaultReminderSound: ReminderSound {
        let stored = ReminderSound(rawValue: defaultReminderSoundRaw)
            ?? ReminderSoundPreferences.fallbackSound
        return ReminderSoundPreferences.accessibleSound(
            for: stored,
            isProUnlocked: proAccessService.isUnlocked
        )
    }

    private var settingsList: some View {
        List {
            proSection
            identitySection
            primarySection
            preferencesAndAboutSection
            versionFooterSection
        }
        .listStyle(.insetGrouped)
        .appCentered(
            maxWidth: AppPageWidth.content,
            iphoneMaxWidth: 760
        )
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(String(localized: "settings.title"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: AppRoute.self, destination: handleAppRoute)
        .toast(message: $viewModel.errorMessage)
        .toast(message: proStatusMessageBinding)
        .task {
            viewModel.reloadSettings()
            viewModel.refreshReminderCount()
        }
        .onReceive(NotificationCenter.default.publisher(for: .reminderStoreDidChange)) { _ in
            viewModel.refreshReminderCount()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: .cloudSettingsDidChangeExternally
            )
        ) { _ in
            appEnvironment.loadSettings()
            viewModel.reloadSettings()
            defaultReminderSoundRaw = ReminderSoundPreferences
                .storedDefault()
                .rawValue
        }
        .sheet(isPresented: $showProPaywall) {
            ProPaywallView()
        }
    }

    private var proSection: some View {
        Section {
            proSectionContent
        }
    }

    private var identitySection: some View {
        Section {
            Button {
                path.append(AppRoute.citySelector)
            } label: {
                currentCityRow
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

            Button {
                path.append(AppRoute.localWorkHours)
            } label: {
                localWorkHoursRow
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        } header: {
            Text(String(localized: "settings.identity.section"))
        }
    }

    private var primarySection: some View {
        Section {
            Button {
                path.append(AppRoute.reminderList)
            } label: {
                reminderRow
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

            Button {
                path.append(AppRoute.reminderSound)
            } label: {
                reminderSoundSettingsRow
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

            Button {
                path.append(AppRoute.customTheme)
            } label: {
                customThemeRow
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        } header: {
            Text(String(localized: "settings.reminders.section"))
        }
    }

    private var cloudSyncRow: some View {
        let presentation = CloudSyncStatusPresentation.make(
            state: cloudSyncStatus.state,
            isUsingCloudStore: appEnvironment.isUsingCloudStore
        )
        let isFailure = appEnvironment.isUsingCloudStore
            && cloudSyncStatus.state == .failed

        return Button {
            path.append(AppRoute.icloudSync)
        } label: {
            SettingsRow(
                icon: "icloud.fill",
                title: String(localized: "settings.icloud.title"),
                subtitle: String(localized: "settings.icloud.subtitle")
            ) {
                HStack(spacing: 6) {
                    Text(presentation.text)
                        .font(
                            isFailure
                                ? .caption.weight(.semibold)
                                : .subheadline
                        )
                        .foregroundStyle(presentation.color)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(2)

                    settingsChevron
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .buttonStyle(.plain)
        .listRowInsets(
            EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
        )
    }

    private var preferencesAndAboutSection: some View {
        Section {
            cloudSyncRow

            Button {
                path.append(AppRoute.addWidgetGuide)
            } label: {
                widgetRow
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

            SettingsRow(
                icon: "clock.fill",
                title: String(localized: "settings.24hour")
            ) {
                Toggle(String(localized: "settings.24hour"), isOn: $viewModel.use24Hour)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            .onChange(of: viewModel.use24Hour) {
                guard appEnvironment.settings.use24Hour
                    != viewModel.use24Hour else {
                    return
                }
                var settings = appEnvironment.settings
                settings.use24Hour = viewModel.use24Hour
                appEnvironment.updateSettings(settings)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

            themePicker

            shareAppLink
            rateAppButton
            contactButton
        } header: {
            Text(String(localized: "settings.support.section"))
        }
    }

    private var versionFooterSection: some View {
        Section {
        } footer: {
            Text(String(format: String(localized: "settings.version"), versionText))
                .font(.footnote)
                .foregroundStyle(Color.primary.opacity(0.62))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
                .padding(.bottom, 12)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings.version.footer")
        }
        .listSectionSpacing(16)
    }

    private var currentCityRow: some View {
        SettingsRow(
            icon: "building.2.fill",
            title: String(localized: "settings.current.city")
        ) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(currentCityDisplayName)
                    .font(.body)
                    .foregroundStyle(.primary)

                if let caption = currentCitySecondaryDisplayName {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.trailing)

            settingsChevron
        }
    }

    private var reminderRow: some View {
        SettingsRow(
            icon: "bell.fill",
            title: String(localized: "reminder.list.title"),
            subtitle: String(localized: "settings.reminder.subtitle")
        ) {
            if viewModel.reminderCount > 0 {
                Text(reminderCountText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            settingsChevron
        }
    }

    private var localWorkHoursRow: some View {
        SettingsRow(
            icon: "briefcase.fill",
            title: String(localized: "settings.work.hours.row"),
            subtitle: localWorkHoursSummary
        ) {
            settingsChevron
        }
    }

    private var localWorkHoursSummary: String {
        let settings = appEnvironment.settings
        return "\(settings.localWorkdays.summary) \(MinuteTime.text(settings.localWorkStartMinutes))–\(MinuteTime.text(settings.localWorkEndMinutes))"
    }

    private var reminderSoundSettingsRow: some View {
        SettingsRow(
            icon: "music.note",
            title: String(localized: "settings.reminder.sound"),
            subtitle: defaultReminderSound.displayName
        ) {
            ProBadge(showsText: false)
            settingsChevron
        }
    }

    private var customThemeRow: some View {
        SettingsRow(
            icon: "paintbrush.fill",
            title: String(localized: "settings.custom.theme"),
            subtitle: String(localized: "settings.custom.theme.subtitle")
        ) {
            ProBadge(showsText: false)
            settingsChevron
        }
    }

    private var currentCityDisplayName: String {
        switch appEnvironment.settings.currentLocation {
        case .systemTimezone:
            return String(localized: "settings.current.city.system")
        case .city(let name, let en, _):
            return CityDisplay.primaryName(cityName: name, cityEn: en)
        }
    }

    private var currentCitySecondaryDisplayName: String? {
        switch appEnvironment.settings.currentLocation {
        case .systemTimezone(let timezoneId):
            let name = CurrentLocation.systemTimezoneName(for: timezoneId)
            let offset = CurrentLocation.utcOffsetText(for: timezoneId)
            return "\(name) · \(offset)"
        case .city(let name, let en, _):
            return CityDisplay.secondaryName(cityName: name, cityEn: en)
        }
    }

    private var widgetRow: some View {
        SettingsRow(
            icon: "square.grid.2x2.fill",
            title: String(localized: "settings.add.widget"),
            subtitle: AppDisplay.text("settings.add.widget.subtitle", AppDisplay.name)
        ) {
            settingsChevron
        }
    }

    private var settingsChevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color(uiColor: .tertiaryLabel))
    }

    private var reminderCountText: String {
        if viewModel.reminderCount == 1 {
            return String(localized: "reminder.list.count.one")
        }
        return String(
            format: String(localized: "reminder.list.count"),
            viewModel.reminderCount
        )
    }

    private var themePicker: some View {
        Button {
            actionSheetPresenter.present(
                AppActionSheetConfiguration(
                    title: String(localized: "settings.theme.section"),
                    actions: ThemeMode.allCases.map { mode in
                        AppActionSheetAction(title: mode.displayName) {
                            handleThemeChange(mode)
                        }
                    },
                    cancelTitle: String(localized: "common.cancel")
                )
            )
        } label: {
            SettingsRow(
                icon: "circle.lefthalf.filled",
                title: String(localized: "settings.theme.section")
            ) {
                Text(viewModel.themeMode.displayName)
                    .font(.body)
                    .foregroundStyle(.secondary)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .tertiaryLabel))
            }
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        .accessibilityLabel(String(localized: "settings.theme.section"))
        .accessibilityValue(viewModel.themeMode.displayName)
        .accessibilityIdentifier("settings.themePicker")
    }

    private var shareAppLink: some View {
        ShareLink(
            item: shareAppMessage,
            subject: Text(String(localized: "share.app.subject"))
        ) {
            SettingsRow(
                icon: "arrowshape.turn.up.right.fill",
                title: String(localized: "settings.share.app")
            ) {
                settingsChevron
            }
        }
        .buttonStyle(.plain)
        .tint(.primary)
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        .accessibilityLabel(String(localized: "settings.share.app"))
    }

    private var rateAppButton: some View {
        Button {
            UIApplication.shared.open(writeReviewURL)
        } label: {
            SettingsRow(
                icon: "star.fill",
                title: String(localized: "settings.rate.app")
            ) {
                settingsChevron
            }
        }
        .buttonStyle(.plain)
        .tint(.primary)
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        .accessibilityLabel(String(localized: "settings.rate.app"))
    }

    private var contactButton: some View {
        Button {
            path.append(AppRoute.contactPage)
        } label: {
            SettingsRow(
                icon: "bubble.left.and.bubble.right.fill",
                title: String(localized: "settings.contact")
            ) {
                settingsChevron
            }
        }
        .buttonStyle(.plain)
        .tint(.primary)
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        .accessibilityLabel(String(localized: "settings.contact"))
    }

    private var proStatusMessageBinding: Binding<String?> {
        Binding(
            get: { proAccessService.statusMessage },
            set: { _ in proAccessService.statusMessage = nil }
        )
    }

    var body: some View {
        NavigationStack(path: $path) {
            settingsList
        }
    }

    @ViewBuilder
    private func handleAppRoute(_ route: AppRoute) -> some View {
        switch route {
        case .citySelector:
            CitySelectorView(
                onCitySelected: { city in
                    appEnvironment.switchCurrentCity(city)
                },
                showsSystemTimezoneOption: true,
                isUsingSystemTimezone: appEnvironment.settings.currentLocation.cityNames == nil,
                onUseSystemTimezone: {
                    appEnvironment.useDeviceTimezoneForCurrentLocation()
                }
            )
        case .icloudSync:
            ICloudSyncInfoView()
        case .reminderList:
            ReminderListView()
        case .addWidgetGuide:
            AddWidgetGuideView()
        case .contactPage:
            ContactView()
        case .customTheme:
            CustomThemeSettingsView()
        case .reminderSound:
            ReminderSoundPickerView(
                title: String(localized: "reminder.sound.default"),
                selectedSound: defaultReminderSound
            ) { sound in
                defaultReminderSoundRaw = sound.rawValue
                Task {
                    let appliedSound = await viewModel.applyDefaultReminderSound(sound)
                    defaultReminderSoundRaw = appliedSound.rawValue
                }
            }
        case .localWorkHours:
            LocalWorkHoursSettingsView()
        default:
            EmptyView()
        }
    }

    private func handleThemeChange(_ newMode: ThemeMode) {
        viewModel.updateTheme(newMode)
        var settings = appEnvironment.settings
        settings.themeMode = newMode
        appEnvironment.updateSettings(settings)
    }

}

private struct SettingsRow<Accessory: View>: View {
    let icon: String
    let title: String
    var subtitle: String?
    var tint: Color = .accentColor
    let accessory: Accessory

    init(
        icon: String,
        title: String,
        subtitle: String? = nil,
        tint: Color = .accentColor,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.tint = tint
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 8)
            accessory
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .alignmentGuide(.listRowSeparatorLeading) { _ in 40 }
    }
}

private struct ProEntryCard: View {
    let title: String
    let actionText: String
    let statusText: String
    let isUnlocked: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var cardBaseColor: Color {
        colorScheme == .dark ? Color(.secondarySystemBackground) : .clear
    }

    private var cardGradientColors: [Color] {
        colorScheme == .dark
            ? [Color.orange.opacity(0.24), Color.orange.opacity(0.08)]
            : [Color.orange.opacity(0.14), Color.orange.opacity(0.04)]
    }

    private var cardBorderColor: Color {
        let opacity: Double
        switch (colorScheme, isUnlocked) {
        case (.dark, true): opacity = 0.38
        case (.dark, false): opacity = 0.26
        case (_, true): opacity = 0.24
        case (_, false): opacity = 0.14
        }
        return Color.orange.opacity(opacity)
    }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.orange, .orange.opacity(0.68)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                Image(systemName: "crown.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundColor(.white)
            }
            .frame(width: 36, height: 36)

            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundColor(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Text(isUnlocked ? statusText : actionText)
                    .font(.footnote.weight(.semibold))

                Image(systemName: isUnlocked ? "checkmark.circle.fill" : "chevron.right")
                    .font(.footnote.weight(.semibold))
            }
            .foregroundColor(.orange)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Color.orange.opacity(colorScheme == .dark ? 0.20 : 0.12),
                in: Capsule()
            )
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(cardBaseColor)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: cardGradientColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(cardBorderColor, lineWidth: 1)
        }
        .shadow(
            color: .black.opacity(colorScheme == .dark ? 0.18 : 0.04),
            radius: colorScheme == .dark ? 8 : 5,
            y: colorScheme == .dark ? 3 : 2
        )
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Contact Page

struct ContactView: View {
    private enum ContactField: Equatable {
        case email
    }

    @Environment(\.dismiss) private var dismiss
    @State private var copiedField: ContactField?

    private let email = "2058914895@qq.com"

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                header
                contactCard
            }
            .padding(.top, 28)
            .padding(.bottom, 40)
            .appCentered(
                maxWidth: AppPageWidth.content,
                iphoneMaxWidth: 680,
                horizontalPadding: 20
            )
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(String(localized: "settings.contact"))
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
    }

    private var header: some View {
        VStack(spacing: 12) {
            Text(String(localized: "contact.headline"))
                .font(.title3.weight(.semibold))

            Text(String(localized: "contact.subtitle"))
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var contactCard: some View {
        VStack(spacing: 0) {
            contactRow(
                icon: "at.circle.fill",
                iconColor: .blue,
                label: String(localized: "contact.emailLabel"),
                value: email,
                field: .email,
                copyLabel: String(localized: "contact.copyEmail")
            )
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        )
    }

    private func contactRow(
        icon: String,
        iconColor: Color,
        label: String,
        value: String,
        field: ContactField,
        copyLabel: String
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(iconColor)

            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.caption)
                    .foregroundColor(.secondary)

                Text(value)
                    .font(.body.weight(.medium))
                    .textSelection(.enabled)
            }

            Spacer(minLength: 8)

            Button {
                copy(value, field: field)
            } label: {
                Image(systemName: copiedField == field ? "checkmark.circle.fill" : "doc.on.doc")
                    .font(.title3)
                    .foregroundColor(copiedField == field ? .green : .blue)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copiedField == field ? String(localized: "contact.copied") : copyLabel)
        }
        .padding(16)
    }

    private func copy(_ value: String, field: ContactField) {
        UIPasteboard.general.string = value
        withAnimation(.easeInOut(duration: 0.2)) {
            copiedField = field
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            guard copiedField == field else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                copiedField = nil
            }
        }
    }
}

#Preview {
    SettingsView()
        .environmentObject(AppEnvironment())
        .environmentObject(ProAccessService())
        .environmentObject(AppActionSheetPresenter())
        .environmentObject(CloudSyncStatusService())
}
