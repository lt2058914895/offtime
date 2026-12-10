import SwiftUI
import Combine

/// 首次启动引导：3 步（欢迎 → 功能介绍 → 添加城市）
struct OnboardingView: View {
    @EnvironmentObject private var appEnvironment: AppEnvironment
    @EnvironmentObject private var cityDataPreloader: CityDataPreloader
    @StateObject private var viewModel = OnboardingViewModel()
    @State private var page = 0

    var body: some View {
        ZStack {
            switch page {
            case 0:
                welcomeStep
            case 1:
                featuresStep
            default:
                addCitiesStep
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .overlay(alignment: .bottom) {
            pageIndicator
                .padding(.bottom, 12)
        }
        .task {
            cityDataPreloader.start()
            viewModel.sync(with: cityDataPreloader.citySnapshots)
        }
        .onChange(of: cityDataPreloader.revision) { _, _ in
            viewModel.sync(with: cityDataPreloader.citySnapshots)
        }
        .overlay(alignment: .topTrailing) {
            if page < 2 {
                Button(String(localized: "onboarding.skip")) {
                    appEnvironment.completeOnboarding()
                }
                .font(.body)
                .foregroundColor(.secondary)
                .padding(.trailing, 20)
                .padding(.top, 8)
            }
        }
    }

    // MARK: - Step 1: 欢迎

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
            nextButton
        }
        .padding(.horizontal)
        .padding(.bottom, 56)
    }

    // MARK: - Step 3: 添加城市

    private var addCitiesStep: some View {
        let currentTimezoneId = appEnvironment.settings.currentCityTimezoneId
            ?? TimeZone.current.identifier
        let currentCityName = appEnvironment.settings.currentCityName
        let currentCityEn = appEnvironment.settings.currentCityEn

        return VStack(spacing: 20) {
            Text(String(localized: "onboarding.cities.title"))
                .font(.title)
                .fontWeight(.bold)
                .accessibilityIdentifier("onboarding.cities.title")
            Text(String(localized: "onboarding.cities.subtitle"))
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            VStack(spacing: 12) {
                ForEach(viewModel.quickCities) { city in
                    let isCurrent = isCurrentCity(
                        city,
                        currentCityName: currentCityName,
                        currentCityEn: currentCityEn,
                        currentTimezoneId: currentTimezoneId
                    )
                    let isAdded = viewModel.isAdded(city)
                    Button {
                        guard !isCurrent else { return }
                        toggleCity(city)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(CityDisplay.primaryName(cityName: city.cityName, cityEn: city.cityEn)).font(.body).fontWeight(.medium)
                                if let secondary = CityDisplay.secondaryName(cityName: city.cityName, cityEn: city.cityEn) {
                                    Text(secondary).font(.caption).foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                            if isCurrent {
                                Text(String(localized: "city.current.badge"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(.accentColor)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.accentColor.opacity(0.12))
                                    .clipShape(Capsule())
                            } else {
                                Image(systemName: isAdded ? "checkmark.circle.fill" : "plus.circle")
                                    .font(.title3)
                                    .foregroundColor(isAdded ? .green : .accentColor)
                            }
                        }
                        .padding(14)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(12)
                    }
                    .buttonStyle(.plain)
                    .disabled(isCurrent)
                    .opacity(isCurrent ? 0.65 : 1)
                    .accessibilityHint(String(localized: isCurrent
                        ? "city.current.hint"
                        : "city.hint.add"))
                }
            }
            .padding(.horizontal)

            Spacer()
            startButton
        }
        .padding(.horizontal)
        .padding(.top, 40)
        .padding(.bottom, 56)
    }

    // MARK: - Step 2: 功能介绍

    private var featuresStep: some View {
        VStack(spacing: 20) {
            Spacer()
            Text(String(localized: "onboarding.features.title"))
                .font(.title)
                .fontWeight(.bold)
                .accessibilityIdentifier("onboarding.features.title")

            VStack(alignment: .leading, spacing: 18) {
                featureRow(icon: "globe",
                           title: "onboarding.features.worldClock",
                           desc: "onboarding.features.worldClock.desc")
                featureRow(icon: "building.2",
                           title: "onboarding.features.manage",
                           desc: "onboarding.features.manage.desc")
                featureRow(icon: "repeat",
                           title: "onboarding.features.converter",
                           desc: "onboarding.features.converter.desc")
                featureRow(icon: "person.2",
                           title: "onboarding.features.meeting",
                           desc: "onboarding.features.meeting.desc")
                featureRow(icon: "bell",
                           title: "onboarding.features.reminder",
                           desc: "onboarding.features.reminder.desc")
                featureRow(icon: "square.grid.2x2",
                           title: "onboarding.features.widget",
                           desc: "onboarding.features.widget.desc")
            }
            .padding(.horizontal, 28)

            Spacer()
            nextButton
        }
        .padding(.horizontal)
        .padding(.bottom, 56)
    }

    private func toggleCity(_ city: OnboardingViewModel.QuickCity) {
        let currentTimezoneId = appEnvironment.settings.currentCityTimezoneId
            ?? TimeZone.current.identifier
        guard !isCurrentCity(
            city,
            currentCityName: appEnvironment.settings.currentCityName,
            currentCityEn: appEnvironment.settings.currentCityEn,
            currentTimezoneId: currentTimezoneId
        ) else {
            return
        }
        viewModel.toggle(city)
    }

    private func isCurrentCity(
        _ city: OnboardingViewModel.QuickCity,
        currentCityName: String?,
        currentCityEn: String?,
        currentTimezoneId: String
    ) -> Bool {
        guard currentCityName != nil || currentCityEn != nil else {
            return city.timezoneId == currentTimezoneId
        }
        return CityIdentity.isSameCity(
            cityName: city.cityName,
            cityEn: city.cityEn,
            timezoneId: city.timezoneId,
            otherCityName: currentCityName,
            otherCityEn: currentCityEn,
            otherTimezoneId: currentTimezoneId
        )
    }

    private func featureRow(icon: String, title: LocalizedStringKey, desc: LocalizedStringKey) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundColor(.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).fontWeight(.semibold)
                Text(desc).font(.caption).foregroundColor(.secondary)
            }
        }
    }

    private var nextButton: some View {
        Button {
            // 不使用分页控件的过渡动画，点击后直接切换当前步骤。
            movePage(by: 1)
        } label: {
            Text(String(localized: "onboarding.next"))
                .font(.headline)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Color.accentColor)
                .cornerRadius(12)
        }
        .padding(.horizontal)
        .accessibilityIdentifier("onboarding.next")
    }

    private var pageIndicator: some View {
        HStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(page == index ? Color.accentColor : Color.secondary.opacity(0.3))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityHidden(true)
    }

    private var startButton: some View {
        Button {
            appEnvironment.completeOnboarding()
        } label: {
            Text(String(localized: "onboarding.start"))
                .font(.headline)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Color.accentColor)
                .cornerRadius(12)
        }
        .padding(.horizontal)
        .accessibilityIdentifier("onboarding.start")
    }

    private func movePage(by offset: Int) {
        let targetPage = min(max(page + offset, 0), 2)
        guard targetPage != page else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            page = targetPage
        }
    }
}

/// 引导页第 3 步的快捷添加城市状态
@MainActor
private final class OnboardingViewModel: ObservableObject {
    @Published var addedCityNames: Set<String> = []

    struct QuickCity: Identifiable {
        let id: String
        let cityName: String
        let cityEn: String
        let timezoneId: String
        let country: String
    }

    /// 几个高频国际城市，供用户一键添加（名称/时区与 cities.json 保持一致）
    let quickCities: [QuickCity] = [
        QuickCity(id: "America/New_York", cityName: "纽约", cityEn: "New York", timezoneId: "America/New_York", country: "US"),
        QuickCity(id: "Europe/London", cityName: "伦敦", cityEn: "London", timezoneId: "Europe/London", country: "GB"),
        QuickCity(id: "Asia/Tokyo", cityName: "东京", cityEn: "Tokyo", timezoneId: "Asia/Tokyo", country: "JP"),
        QuickCity(id: "Europe/Paris", cityName: "巴黎", cityEn: "Paris", timezoneId: "Europe/Paris", country: "FR"),
    ]

    private let cityService = CityService.shared
    private var cityIDsByIdentity: [String: UUID] = [:]

    func isAdded(_ city: QuickCity) -> Bool {
        addedCityNames.contains(city.cityName)
    }

    func sync(with snapshots: [CityRecordSnapshot]) {
        cityIDsByIdentity = Dictionary(uniqueKeysWithValues: snapshots.map {
            (
                CityIdentity.key(cityEn: $0.cityEn, timezoneId: $0.timezoneId),
                $0.id
            )
        })
        addedCityNames = Set(snapshots.map(\.cityName))
    }

    func toggle(_ city: QuickCity) {
        if isAdded(city) {
            let key = CityIdentity.key(cityEn: city.cityEn, timezoneId: city.timezoneId)
            if let existingID = cityIDsByIdentity[key] {
                do {
                    try cityService.deleteCity(id: existingID)
                    addedCityNames.remove(city.cityName)
                    cityIDsByIdentity.removeValue(forKey: key)
                } catch {
                    // 删除失败时保持 UI 与 DB 一致（仍显示已添加）
                }
            }
        } else {
            do {
                let id = try cityService.addCity(
                    cityName: city.cityName,
                    cityEn: city.cityEn,
                    timezoneId: city.timezoneId,
                    country: city.country
                )
                addedCityNames.insert(city.cityName)
                cityIDsByIdentity[
                    CityIdentity.key(cityEn: city.cityEn, timezoneId: city.timezoneId)
                ] = id
            } catch {
                // 添加失败（如重复）时不更新 UI，避免状态与 DB 不一致
            }
        }
    }
}

#Preview {
    OnboardingView()
        .environmentObject(AppEnvironment())
        .environmentObject(CityDataPreloader.shared)
}
