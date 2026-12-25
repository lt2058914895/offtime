import SwiftUI

struct CitySelectorView: View {
    @StateObject private var viewModel = CityPickerViewModel()
    @Environment(\.dismiss) private var dismiss
    
    let onCitySelected: (CitySuggestion) -> Void
    let savedCities: [CityRecordSnapshot]
    let onSavedCitySelected: ((CityRecordSnapshot) -> Void)?
    let showsSystemTimezoneOption: Bool
    let isUsingSystemTimezone: Bool
    let onUseSystemTimezone: (() -> Void)?

    init(
        onCitySelected: @escaping (CitySuggestion) -> Void,
        savedCities: [CityRecordSnapshot] = [],
        onSavedCitySelected: ((CityRecordSnapshot) -> Void)? = nil,
        showsSystemTimezoneOption: Bool = false,
        isUsingSystemTimezone: Bool = false,
        onUseSystemTimezone: (() -> Void)? = nil
    ) {
        self.onCitySelected = onCitySelected
        self.savedCities = savedCities
        self.onSavedCitySelected = onSavedCitySelected
        self.showsSystemTimezoneOption = showsSystemTimezoneOption
        self.isUsingSystemTimezone = isUsingSystemTimezone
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
                        Image(
                            systemName: isUsingSystemTimezone
                                ? "checkmark.circle.fill"
                                : "chevron.right"
                        )
                        .font(isUsingSystemTimezone ? .title3 : .caption.weight(.semibold))
                        .foregroundStyle(
                            isUsingSystemTimezone ? Color.accentColor : Color.secondary
                        )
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
                searchText: $viewModel.searchText,
                showAddButton: false,
                savedCities: savedCities,
                onCitySelected: { city in
                    viewModel.recordUsage(city)
                    onCitySelected(city)
                    dismiss()
                },
                onSavedCitySelected: savedCitySelectionHandler
            )
        }
        .appCentered(
            maxWidth: AppPageWidth.content,
            iphoneMaxWidth: 820
        )
        .background(Color(.systemGroupedBackground))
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
    }

    private var systemTimezoneDetail: String {
        let timezoneId = TimeZone.autoupdatingCurrent.identifier
        let name = CurrentLocation.systemTimezoneName(for: timezoneId)
        let offset = CurrentLocation.utcOffsetText(for: timezoneId)
        return "\(name) · \(offset)"
    }

    private var savedCitySelectionHandler: ((CityRecordSnapshot) -> Void)? {
        guard let onSavedCitySelected else { return nil }
        return { city in
            viewModel.recordUsage(
                cityName: city.cityName,
                cityEn: city.cityEn,
                timezoneId: city.timezoneId
            )
            onSavedCitySelected(city)
            dismiss()
        }
    }
}

#Preview {
    CitySelectorView(onCitySelected: { _ in })
}
