import SwiftUI

struct CitySelectorView: View {
    @StateObject private var viewModel = CityPickerViewModel()
    @State private var searchText = ""
    @Environment(\.dismiss) private var dismiss
    
    let onCitySelected: (CitySuggestion) -> Void
    let showsSystemTimezoneOption: Bool
    let onUseSystemTimezone: (() -> Void)?

    init(
        onCitySelected: @escaping (CitySuggestion) -> Void,
        showsSystemTimezoneOption: Bool = false,
        onUseSystemTimezone: (() -> Void)? = nil
    ) {
        self.onCitySelected = onCitySelected
        self.showsSystemTimezoneOption = showsSystemTimezoneOption
        self.onUseSystemTimezone = onUseSystemTimezone
    }
    
    var body: some View {
        VStack(spacing: 0) {
            if showsSystemTimezoneOption {
                Button {
                    onUseSystemTimezone?()
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "iphone")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "city.selector.use.system.timezone"))
                                .font(.body.weight(.medium))
                                .foregroundStyle(Color.primary)
                            Text(systemTimezoneDetail)
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color(.secondarySystemGroupedBackground))
                }
                .buttonStyle(.plain)
                Divider()
            }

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

    private var systemTimezoneDetail: String {
        let timezoneId = TimeZone.current.identifier
        let name = CurrentLocation.systemTimezoneName(for: timezoneId)
        let offset = CurrentLocation.utcOffsetText(for: timezoneId)
        return "\(name) · \(offset)"
    }
}

#Preview {
    CitySelectorView(onCitySelected: { _ in })
}
