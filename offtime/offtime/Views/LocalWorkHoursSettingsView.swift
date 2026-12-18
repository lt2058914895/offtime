import SwiftUI

/// 全局“我的工作时间”设置。所有城市比较共用这里的每周工作日与每日时段。
struct LocalWorkHoursSettingsView: View {
    @EnvironmentObject private var appEnvironment: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @State private var workdays = AppSettings.storedLocalWorkdays
    @State private var startMinutes = AppSettings.storedLocalWorkHours.startMinutes
    @State private var endMinutes = AppSettings.storedLocalWorkHours.endMinutes

    var body: some View {
        ScrollView {
            workHoursCard
                .padding(.top, 8)
                .padding(.bottom, 24)
                .appCentered(
                    maxWidth: AppPageWidth.content,
                    iphoneMaxWidth: 592,
                    horizontalPadding: 16
                )
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(String(localized: "settings.work.hours"))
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
            applySettings(appEnvironment.settings)
        }
        .onChange(of: workdays) { _, _ in
            saveSettings()
        }
        .onChange(of: startMinutes) { _, _ in
            saveSettings()
        }
        .onChange(of: endMinutes) { _, _ in
            saveSettings()
        }
    }

    private var workHoursCard: some View {
        VStack(spacing: 0) {
            Text(String(localized: "settings.work.hours.hint"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .background(Color.accentColor.opacity(0.07))

            VStack(alignment: .leading, spacing: 0) {
                workdaysGroup

                Rectangle()
                    .fill(Color(.separator).opacity(0.35))
                    .frame(height: 0.5)
                    .padding(.vertical, 18)

                dailyHoursGroup
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 20)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.04), radius: 18, x: 0, y: 8)
    }

    private var workdaysGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(
                icon: "calendar",
                title: "detail.workdays.title",
                summary: workdays.summary
            )
            .padding(.bottom, 8)

            WorkweekInlineEditor(workweek: $workdays)
        }
    }

    private var dailyHoursGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(
                icon: "clock",
                title: "detail.work.dailyHours",
                summary: workHoursSummary
            )
            .padding(.bottom, 8)

            WorkHoursInlineEditor(
                startMinutes: $startMinutes,
                endMinutes: $endMinutes,
                showsTitle: false,
                usesCardRowStyle: true
            )
        }
    }

    private func sectionHeader(
        icon: String,
        title: LocalizedStringKey,
        summary: String
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 34, height: 34)
                .background(Color.accentColor.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Text(summary)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
            }

            Spacer(minLength: 0)
        }
    }

    private func applySettings(_ settings: AppSettings) {
        workdays = settings.localWorkdays
        startMinutes = settings.localWorkHours.startMinutes
        endMinutes = settings.localWorkHours.endMinutes
    }

    private var workHoursSummary: String {
        "\(MinuteTime.text(startMinutes))–\(MinuteTime.text(endMinutes))"
    }

    private func saveSettings() {
        var updated = appEnvironment.settings
        updated.localWorkdays = workdays
        updated.localWorkHours = WorkHours(
            startMinutes: startMinutes,
            endMinutes: endMinutes
        )
        guard updated.localWorkdays != appEnvironment.settings.localWorkdays
            || updated.localWorkHours != appEnvironment.settings.localWorkHours else {
            return
        }
        appEnvironment.updateSettings(updated)
    }
}
