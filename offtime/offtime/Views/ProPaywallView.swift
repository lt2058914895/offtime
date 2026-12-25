import SwiftUI

struct ProPaywallView: View {
    @EnvironmentObject private var proAccessService: ProAccessService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    header
                    featureList
                    upcomingFeatureRow
                    purchaseSection
                }
                .padding(.vertical, 20)
                .appCentered(
                    maxWidth: AppPageWidth.content,
                    iphoneMaxWidth: 600,
                    horizontalPadding: 20
                )
            }
            .background(Color(.systemGroupedBackground))
            .toolbar {
                AppToolbarItem(placement: .navigationBarLeading) {
                    AppNavigationIconButton(
                        systemImage: "xmark.circle.fill",
                        accessibilityLabel: String(localized: "common.close"),
                        font: .body,
                        foregroundColor: .secondary,
                        action: { dismiss() }
                    )
                }

                AppToolbarItem(placement: .navigationBarTrailing) {
                    AppNavigationTextButton(
                        title: String(localized: "pro.restore"),
                        isEnabled: !proAccessService.isProcessing
                    ) {
                        Task { await proAccessService.restore() }
                    }
                }
            }
            .toast(message: Binding(
                get: { proAccessService.statusMessage },
                set: { _ in proAccessService.statusMessage = nil }
            ))
            .task {
                await proAccessService.refreshEntitlements()
                await proAccessService.refreshProductsIfNeeded()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task {
                    await proAccessService.refreshEntitlements()
                    await proAccessService.refreshProductsIfNeeded()
                }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            Image(systemName: "crown.fill")
                .font(.system(size: 44))
                .foregroundStyle(.orange)
            Text(AppDisplay.text("pro.paywall.headline", AppDisplay.name))
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
        }
        .padding(.top, 16)
    }

    private var featureList: some View {
        VStack(spacing: 12) {
            featureRow(
                title: String(localized: "pro.feature.themes.title"),
                detail: String(localized: "pro.feature.themes.detail")
            )
            featureRow(
                title: String(localized: "pro.feature.sounds.title"),
                detail: String(localized: "pro.feature.sounds.detail")
            )
            featureRow(
                title: String(localized: "pro.feature.avoidExisting.title"),
                detail: String(localized: "pro.feature.avoidExisting.detail")
            )
            featureRow(
                title: String(localized: "pro.feature.groups.title"),
                detail: String(localized: "pro.feature.groups.detail")
            )
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(18)
    }

    private var upcomingFeatureRow: some View {
        HStack(spacing: 7) {
            Image(systemName: "sparkles")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.orange)

            Text(String(localized: "pro.feature.upcoming"))
                .font(.footnote.weight(.medium))
                .foregroundColor(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
    }

    private var purchaseSection: some View {
        VStack(spacing: 12) {
            if proAccessService.isRestoring {
                restoringRow
            } else {
                if proAccessService.isUnlocked {
                    Text(String(localized: "pro.status.unlocked"))
                        .font(.headline)
                        .foregroundColor(.orange)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 15)
                        .frame(maxWidth: .infinity)
                        .background(Color.orange.opacity(0.12))
                        .cornerRadius(14)
                } else {
                    purchaseButton
                }

                if shouldShowProductRetry {
                    productRetryHint
                }
            }

            Text(String(localized: "pro.purchase.note"))
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var restoringRow: some View {
        HStack(spacing: 8) {
            ProgressView()
                .tint(.white)
            Text(String(localized: "pro.restore.processing"))
                .font(.headline)
        }
        .foregroundColor(.white)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(Color.accentColor)
        .cornerRadius(14)
        .accessibilityElement(children: .combine)
    }

    private var shouldShowProductRetry: Bool {
        proAccessService.product == nil
            && proAccessService.hasAttemptedProductLoad
            && !proAccessService.isLoadingProducts
            && !proAccessService.isUnlocked
    }

    private var productRetryHint: some View {
        VStack(spacing: 6) {
            Text(String(localized: "pro.product.unavailable"))
                .font(.caption)
                .foregroundColor(.secondary)

            Button {
                Task { await proAccessService.reloadProducts() }
            } label: {
                Text(String(localized: "pro.product.retry"))
                    .font(.footnote.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var purchaseButton: some View {
        Button {
            Task {
                await proAccessService.purchase()
                if proAccessService.isUnlocked {
                    dismiss()
                }
            }
        } label: {
            HStack(spacing: 8) {
                if proAccessService.isPurchasing {
                    ProgressView()
                        .tint(.white)
                    Text(String(localized: "pro.purchase.processing"))
                        .font(.headline)
                } else if proAccessService.isLoadingProducts {
                    ProgressView()
                        .tint(.white)
                } else {
                    Text(String(localized: "pro.purchase"))
                        .font(.headline)

                    if let priceText = proAccessService.priceText {
                        Text(priceText)
                            .font(.headline)
                    }
                }
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Color.accentColor)
            .cornerRadius(14)
        }
        .disabled(proAccessService.product == nil)
    }

    private func featureRow(title: String, detail: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.green)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

#Preview {
    ProPaywallView()
        .environmentObject(ProAccessService())
}
