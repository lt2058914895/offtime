import SwiftUI

struct CityPickerView: View {
    @StateObject private var viewModel = CityPickerViewModel()
    @State private var toastMessage: String?
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var cityDataCoordinator: CityDataCoordinator
    
    let onCitySelected: (CitySuggestion) -> Void

    init(
        onCitySelected: @escaping (CitySuggestion) -> Void,
        currentCityName: String? = nil,
        currentCityEn: String? = nil,
        currentTimezoneId: String? = nil
    ) {
        self.onCitySelected = onCitySelected
        _viewModel = StateObject(wrappedValue: CityPickerViewModel(
            currentCityName: currentCityName,
            currentCityEn: currentCityEn,
            currentTimezoneId: currentTimezoneId
        ))
    }
    
    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            CitySearchListView(
                viewModel: viewModel,
                searchText: $viewModel.searchText,
                showAddButton: true,
                onCitySelected: { city in
                    selectCity(city)
                }
            )
            .appCentered(
                maxWidth: AppPageWidth.content,
                iphoneMaxWidth: 820
            )
        }
        .navigationTitle(String(localized: "city.picker.title"))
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
        .task {
            await viewModel.prepare()
            viewModel.syncAddedCities(cityDataCoordinator.cities)
        }
        .onChange(of: cityDataCoordinator.revision) { _, _ in
            viewModel.syncAddedCities(cityDataCoordinator.cities)
        }
        .toast(message: $toastMessage)
    }
    
    private func selectCity(_ city: CitySuggestion) {
        Task {
            if viewModel.isCurrentCity(city) {
                toastMessage = String(localized: "city.current.hint")
                return
            }
            let exists = viewModel.checkCityExists(
                cityEn: city.cityEn,
                timezoneId: city.timezoneId
            )
            if exists {
                toastMessage = String(localized: "clock.city.exists")
                return
            }
            
            viewModel.recordUsage(city)
            onCitySelected(city)
        }
    }
}

#Preview {
    CityPickerView(onCitySelected: { _ in })
        .environmentObject(CityDataCoordinator())
}
