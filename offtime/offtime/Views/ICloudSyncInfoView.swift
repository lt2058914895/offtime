import SwiftUI
import UIKit

struct ICloudSyncInfoView: View {
    @EnvironmentObject private var appEnvironment: AppEnvironment
    @EnvironmentObject private var cloudSyncStatus: CloudSyncStatusService
    @Environment(\.dismiss) private var dismiss
    @State private var statusMessage: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                refreshStatusButton
                    .padding(.top, 16)
                    .padding(.bottom, 24)
                benefitsSection
                instructionsSection
                    .padding(.top, 16)
                if requiresSystemSettings {
                    openSystemSettingsButton
                        .padding(.top, 16)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
            .appCentered(
                maxWidth: AppPageWidth.content,
                iphoneMaxWidth: 680,
                horizontalPadding: 16
            )
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(String(localized: "settings.icloud.title"))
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
        .toast(message: $statusMessage)
    }

    private var presentation: CloudSyncStatusPresentation {
        CloudSyncStatusPresentation.make(
            state: cloudSyncStatus.state,
            isUsingCloudStore: appEnvironment.isUsingCloudStore
        )
    }

    private var header: some View {
        VStack(spacing: 12) {
            Image(systemName: "icloud.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            Text(String(localized: "icloud.sync.page.subtitle"))
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text(String(localized: "icloud.sync.status.systemManaged"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 16)
    }

    private var benefitsSection: some View {
        infoSection(
            title: String(localized: "icloud.sync.benefits.title")
        ) {
            benefitRow(
                icon: "arrow.triangle.2.circlepath",
                title: String(localized: "icloud.sync.benefit.sync.title"),
                detail: String(localized: "icloud.sync.benefit.sync.detail")
            )

            Divider()

            benefitRow(
                icon: "arrow.clockwise",
                title: String(localized: "icloud.sync.benefit.restore.title"),
                detail: String(localized: "icloud.sync.benefit.restore.detail")
            )

            Divider()

            benefitRow(
                icon: "lock.fill",
                title: String(localized: "icloud.sync.benefit.private.title"),
                detail: String(localized: "icloud.sync.benefit.private.detail")
            )
        }
    }

    private var instructionsSection: some View {
        infoSection(
            title: String(localized: "icloud.sync.devices.title"),
            subtitle: String(localized: "icloud.sync.devices.note")
        ) {
            instructionBlock(
                icon: "iphone",
                title: String(localized: "icloud.sync.device.apple.title"),
                steps: [
                    String(localized: "icloud.sync.device.apple.step1"),
                    String(localized: "icloud.sync.device.apple.step2"),
                    String(localized: "icloud.sync.device.apple.step3")
                ]
            )

            Divider()

            instructionBlock(
                icon: "macbook",
                title: String(localized: "icloud.sync.device.mac.title"),
                steps: [
                    String(localized: "icloud.sync.device.mac.step1"),
                    String(localized: "icloud.sync.device.mac.step2"),
                    String(localized: "icloud.sync.device.mac.step3")
                ]
            )
        }
    }

    private var refreshStatusButton: some View {
        let failureDetail = cloudSyncStatus.failureDetail
        let isBusy = appEnvironment.isUsingCloudStore
            && (
                cloudSyncStatus.state == .checking
                    || cloudSyncStatus.state.isSyncing
            )
        let foregroundColor: Color = failureDetail == nil
            ? presentation.color
            : .orange
        let backgroundColor = foregroundColor.opacity(0.10)

        return Button {
            Task {
                await appEnvironment.refreshICloudSyncStatus()
                let updatedPresentation = CloudSyncStatusPresentation.make(
                    state: cloudSyncStatus.state,
                    isUsingCloudStore: appEnvironment.isUsingCloudStore
                )
                statusMessage = cloudSyncStatus.failureDetail
                    ?? updatedPresentation.text
            }
        } label: {
            HStack(spacing: 8) {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(foregroundColor)
                    Text(presentation.text)
                } else {
                    if let failureDetail {
                        Text(failureDetail)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(presentation.text)
                    }

                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .fixedSize()
                        .layoutPriority(2)
                        .accessibilityHidden(true)
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(
                backgroundColor,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .accessibilityHint(
            Text(
                isBusy
                    ? ""
                    : String(localized: "icloud.sync.action.refresh.hint")
            )
        )
    }

    private var openSystemSettingsButton: some View {
        Button {
            openSystemSettings()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "gearshape.fill")
                Text(
                    String(
                        localized: "settings.icloud.help.openSettings"
                    )
                )
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(
                Color.accentColor,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private var requiresSystemSettings: Bool {
        !appEnvironment.isUsingCloudStore
            || cloudSyncStatus.state == .accountUnavailable
            || cloudSyncStatus.state == .permissionDenied
    }

    private func infoSection<Content: View>(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func benefitRow(
        icon: String,
        title: String,
        detail: String
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28, height: 28)
                .background(
                    Color.accentColor.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))

                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func instructionBlock(
        icon: String,
        title: String,
        steps: [String]
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)

                Text(title)
                    .font(.subheadline.weight(.semibold))
            }

            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 9) {
                    Text("\(index + 1)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 20, height: 20)
                        .background(
                            Color.accentColor.opacity(0.12),
                            in: Circle()
                        )

                    Text(step)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func openSystemSettings() {
        guard let url = URL(
            string: UIApplication.openSettingsURLString
        ) else {
            return
        }
        UIApplication.shared.open(url)
    }
}
