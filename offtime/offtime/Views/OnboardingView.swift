import SwiftUI

/// 首启引导：欢迎 → 确定本地时间基准。
struct OnboardingView: View {
    @EnvironmentObject private var appEnvironment: AppEnvironment
    @State private var page = 0
    @State private var isShowingCitySelector = false

    var body: some View {
        ZStack {
            switch page {
            case 0:
                welcomeStep
            default:
                localTimeStep
            }
        }
        .frame(
            maxWidth: AppDeviceLayout.usesTabletLayout
                ? AppPageWidth.content
                : 560
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .overlay(alignment: .bottom) {
            pageIndicator
                .padding(.bottom, 12)
        }
        .overlay(alignment: .topLeading) {
            if page > 0 {
                Button {
                    page = 0
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .foregroundStyle(.secondary)
                .accessibilityLabel(String(localized: "common.back"))
            }
        }
        .task {
            appEnvironment.loadSettings()
        }
        .sheet(isPresented: $isShowingCitySelector) {
            NavigationStack {
                CitySelectorView(
                    onCitySelected: { city in
                        appEnvironment.switchCurrentCity(city)
                    },
                    showsSystemTimezoneOption: true,
                    isUsingSystemTimezone: isUsingSystemTimezone,
                    onUseSystemTimezone: {
                        appEnvironment.useDeviceTimezoneForCurrentLocation()
                    }
                )
            }
        }
    }

    private var welcomeStep: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "globe")
                .font(.system(size: 80))
                .foregroundColor(.accentColor)
            Text(AppDisplay.text("onboarding.welcome.title", AppDisplay.name))
                .font(.largeTitle)
                .fontWeight(.bold)
                .multilineTextAlignment(.center)
            Text(String(localized: "onboarding.welcome.subtitle"))
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
            primaryButton(
                title: String(localized: "onboarding.next"),
                accessibilityIdentifier: "onboarding.next"
            ) {
                page = 1
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 56)
    }

    private var localTimeStep: some View {
        let timezoneId = appEnvironment.settings.currentLocation.timezoneId
        let timezoneName = CurrentLocation.systemTimezoneName(for: timezoneId)
        let offset = CurrentLocation.utcOffsetText(for: timezoneId)

        return VStack(spacing: 20) {
            Spacer()
            Image(systemName: "clock.badge.checkmark")
                .font(.system(size: 58))
                .foregroundColor(.accentColor)
            Text(String(localized: "onboarding.localTime.title"))
                .font(.title)
                .fontWeight(.bold)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("onboarding.localTime.title")
            Text(
                String(
                    format: String(localized: "onboarding.localTime.subtitle"),
                    "\(timezoneName) · \(offset)"
                )
            )
            .font(.body)
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)

            VStack(spacing: 12) {
                locationOption(
                    icon: "iphone",
                    title: String(localized: "onboarding.localTime.deviceTimezone"),
                    subtitle: "\(timezoneName) · \(offset)",
                    isSelected: isUsingSystemTimezone,
                    accessibilityIdentifier: "onboarding.useDeviceTimezone"
                ) {
                    appEnvironment.useDeviceTimezoneForCurrentLocation()
                }

                locationOption(
                    icon: "building.2",
                    title: String(localized: "onboarding.localTime.chooseCity"),
                    subtitle: selectedCityDisplayName
                        ?? String(localized: "onboarding.localTime.chooseCity.detail"),
                    isSelected: !isUsingSystemTimezone,
                    accessibilityIdentifier: "onboarding.selectCity"
                ) {
                    isShowingCitySelector = true
                }
            }

            Spacer()
            primaryButton(
                title: String(localized: "onboarding.start"),
                accessibilityIdentifier: "onboarding.start"
            ) {
                appEnvironment.completeOnboarding()
            }
        }
        .padding(.horizontal)
        .padding(.top, 24)
        .padding(.bottom, 56)
    }

    private var isUsingSystemTimezone: Bool {
        appEnvironment.settings.currentLocation.cityNames == nil
    }

    private var selectedCityDisplayName: String? {
        guard let names = appEnvironment.settings.currentLocation.cityNames else {
            return nil
        }
        return CityDisplay.primaryName(cityName: names.name, cityEn: names.en)
    }

    private func locationOption(
        icon: String,
        title: String,
        subtitle: String,
        isSelected: Bool,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundColor(.accentColor)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundColor(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(isSelected ? .accentColor : .secondary)
            }
            .padding(14)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private func primaryButton(
        title: String,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Color.accentColor)
                .cornerRadius(12)
        }
        .padding(.horizontal)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var pageIndicator: some View {
        HStack(spacing: 8) {
            ForEach(0..<2, id: \.self) { index in
                Circle()
                    .fill(page == index ? Color.accentColor : Color.secondary.opacity(0.3))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityHidden(true)
    }
}

#Preview {
    OnboardingView()
        .environmentObject(AppEnvironment())
}
