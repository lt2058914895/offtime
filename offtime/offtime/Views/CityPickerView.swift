import SwiftUI

struct CityPickerView: View {
    @StateObject private var viewModel = CityPickerViewModel()
    @Environment(\.dismiss) private var dismiss
    
    let onCitySelected: (CitySuggestion) -> Void

    init(
        onCitySelected: @escaping (CitySuggestion) -> Void
    ) {
        self.onCitySelected = onCitySelected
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
        }
    }
    
    private func selectCity(_ city: CitySuggestion) {
        viewModel.recordUsage(city)
        onCitySelected(city)
    }
}

#Preview {
    CityPickerView(onCitySelected: { _ in })
}
