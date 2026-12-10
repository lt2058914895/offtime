import SwiftUI

struct CitySelectorView: View {
    @StateObject private var viewModel = CityPickerViewModel()
    @State private var searchText = ""
    @Environment(\.dismiss) private var dismiss
    
    let onCitySelected: (CitySuggestion) -> Void
    
    var body: some View {
        ZStack {
            CitySearchListView(
                viewModel: viewModel,
                searchText: $searchText,
                showAddButton: false,
                onCitySelected: { city in
                    onCitySelected(city)
                    dismiss()
                }
            )
        }
        .navigationTitle(String(localized: "city.selector.title"))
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
            await Task.yield()
            await viewModel.prepare()
        }
        .onChange(of: searchText) { _, newValue in
            viewModel.searchText = newValue
        }
    }
}

#Preview {
    CitySelectorView(onCitySelected: { _ in })
}
