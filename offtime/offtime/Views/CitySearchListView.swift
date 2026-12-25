import SwiftUI

/// 城市搜索列表的共享组件，供 CityPickerView 和 CitySelectorView 复用
struct CitySearchListView: View {
    @ObservedObject var viewModel: CityPickerViewModel
    @Binding var searchText: String
    let showAddButton: Bool
    let savedCities: [CityRecordSnapshot]
    let onCitySelected: (CitySuggestion) -> Void
    let onSavedCitySelected: ((CityRecordSnapshot) -> Void)?
    @State private var isFarFromTop = false

    init(
        viewModel: CityPickerViewModel,
        searchText: Binding<String>,
        showAddButton: Bool,
        savedCities: [CityRecordSnapshot] = [],
        onCitySelected: @escaping (CitySuggestion) -> Void,
        onSavedCitySelected: ((CityRecordSnapshot) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self._searchText = searchText
        self.showAddButton = showAddButton
        self.savedCities = savedCities
        self.onCitySelected = onCitySelected
        self.onSavedCitySelected = onSavedCitySelected
    }

    var body: some View {
        AppAdaptiveWidth { widthClass in
            citySearchContent(
                usesExpandedSearchBar:
                    AppDeviceLayout.usesTabletLayout
                    && widthClass.isRegularOrWide
            )
        }
    }

    private func citySearchContent(usesExpandedSearchBar: Bool) -> some View {
        ZStack {
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    searchBar(usesExpandedSearchBar: usesExpandedSearchBar)

                    List {
                        if viewModel.isSearching {
                            searchContent
                        } else {
                            browseContent
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollDismissesKeyboard(.immediately)
                    .coordinateSpace(name: "citySearchList")
                    .onPreferenceChange(CityScrollOffsetKey.self) { offset in
                        let newValue = offset < -240
                        if isFarFromTop != newValue {
                            isFarFromTop = newValue
                        }
                    }
                    .overlay(alignment: .trailing) {
                        if !viewModel.isSearching && viewModel.viewState == .idle {
                            indexBar { code in
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    proxy.scrollTo(code, anchor: .top)
                                }
                            }
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if showBackToTop {
                            Button {
                                withAnimation(.easeInOut(duration: 0.3)) {
                                    if let firstSectionID = firstBrowseSectionID {
                                        proxy.scrollTo(firstSectionID, anchor: .top)
                                    }
                                }
                            } label: {
                                VStack(spacing: 1) {
                                    Image(systemName: "arrow.up")
                                        .font(.headline.weight(.semibold))
                                    Text(String(localized: "city.back.to.top.short"))
                                        .font(.caption2.weight(.medium))
                                }
                                .foregroundColor(.white)
                                .frame(width: 46, height: 46)
                                .background(Circle().fill(Color.accentColor))
                                .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
                            }
                            .padding(.trailing, 18)
                            .padding(.bottom, 28)
                            .accessibilityLabel(String(localized: "city.back.to.top"))
                        }
                    }
                }
            }

            if viewModel.viewState == .loading {
                LoadingView()
            }
        }
    }

    private var showBackToTop: Bool {
        !viewModel.isSearching
            && viewModel.viewState == .idle
            && isFarFromTop
    }

    private var firstBrowseSectionID: String? {
        shouldShowSavedCities ? "city-usage-saved" : viewModel.firstBrowseSectionID
    }

    private var shouldShowSavedCities: Bool {
        onSavedCitySelected != nil && !savedCities.isEmpty
    }

    private var filteredSavedCities: [CityRecordSnapshot] {
        guard onSavedCitySelected != nil else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return savedCities }

        return savedCities.filter { city in
            let searchableValues = [
                CityDisplay.primaryName(
                    cityName: city.cityName,
                    cityEn: city.cityEn,
                    customName: city.customName
                ),
                CityDisplay.secondaryName(
                    cityName: city.cityName,
                    cityEn: city.cityEn,
                    customName: city.customName
                ),
                city.cityName,
                city.cityEn,
                city.customName
            ]
            return searchableValues
                .compactMap { $0 }
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    // MARK: - 浏览（按国家分组）

    @ViewBuilder
    private var browseContent: some View {
        savedCitiesContent

        if !viewModel.favoriteCities.isEmpty {
            Section(header: usageHeader(
                title: String(localized: "city.usage.favorites"),
                systemImage: "star.fill"
            )) {
                ForEach(viewModel.favoriteCities) { city in
                    cityRow(
                        city,
                        countryName: usageCountryName(for: city.country)
                    )
                }
            }
            .id("city-usage-favorites")
        }

        if !viewModel.recentCities.isEmpty {
            Section(header: usageHeader(
                title: String(localized: "city.usage.recent"),
                systemImage: "clock.arrow.circlepath"
            )) {
                ForEach(viewModel.recentCities) { city in
                    cityRow(
                        city,
                        countryName: usageCountryName(for: city.country)
                    )
                }
            }
            .id("city-usage-recent")
        }

        ForEach(viewModel.cityGroups) { group in
            Section(header: groupHeader(
                group,
                tracksScrollOffset: group.code == viewModel.cityGroups.first?.code
            )) {
                ForEach(group.cities) { city in
                    cityRow(city, countryName: nil)
                }
            }
            .id(group.code)
        }
    }

    @ViewBuilder
    private var savedCitiesContent: some View {
        if !filteredSavedCities.isEmpty {
            Section(header: usageHeader(
                title: String(localized: "city.selector.saved"),
                systemImage: "bookmark.fill"
            )) {
                ForEach(filteredSavedCities) { city in
                    savedCityRow(city)
                }
            }
            .id("city-usage-saved")
        }
    }

    // MARK: - 搜索（扁平结果）

    @ViewBuilder
    private var searchContent: some View {
        savedCitiesContent

        if viewModel.selectedCountry != nil {
            ForEach(viewModel.selectedCountryCities) { city in
                cityRow(city, countryName: nil)
            }
        } else if viewModel.isSearchPending
                    && viewModel.searchResults.isEmpty
                    && viewModel.matchedCountries.isEmpty {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        } else if viewModel.searchResults.isEmpty
                    && viewModel.matchedCountries.isEmpty
                    && filteredSavedCities.isEmpty {
            noResultsSection
        } else {
            if !viewModel.matchedCountries.isEmpty {
                countryResultsSection
            }
            if !viewModel.searchResults.isEmpty {
                Section {
                    Text(
                        LocalizedCountText.message(
                            singularKey: "city.search.count.one",
                            pluralKey: "city.search.count.many",
                            count: viewModel.searchResults.count
                        )
                    )
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                ForEach(viewModel.searchResults) { result in
                    cityRow(
                        result.city,
                        countryName: result.countryName,
                        regionName: result.regionName
                    )
                }
            }
        }
    }

    // MARK: - 国家匹配结果

    private var countryResultsSection: some View {
        Section {
            ForEach(viewModel.matchedCountries) { match in
                Button {
                    viewModel.selectCountry(match)
                } label: {
                    HStack(spacing: 12) {
                        Text(flagEmoji(for: match.code))
                            .font(.system(size: 26))
                            .frame(width: 36)
                        Text(match.name)
                            .font(.body.weight(.medium))
                        Spacer()
                        Text("\(match.cities.count)")
                            .font(.caption.weight(.medium))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color(.systemGray5))
                            .clipShape(Capsule())
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Color(.systemGray3))
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color(.secondarySystemGroupedBackground))
            }
        } header: {
            Text(String(localized: "city.search.country"))
                .font(.footnote.weight(.semibold))
                .foregroundColor(.secondary)
                .textCase(nil)
        }
    }

    // MARK: - 字母索引条

    private func indexBar(onSelect: @escaping (String) -> Void) -> some View {
        let letters = ["★"] + viewModel.indexLetters
        return VStack(spacing: 2) {
            ForEach(letters, id: \.self) { letter in
                Button {
                    let target = letter == "★"
                        ? firstBrowseSectionID
                        : viewModel.cityGroups.first(where: { $0.indexLetter == letter })?.code
                    if let target {
                        onSelect(target)
                    }
                } label: {
                    Text(letter)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 18, height: 15)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 3)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.trailing, 2)
        .accessibilityLabel(String(localized: "city.search.index"))
    }

    // MARK: - 分组头

    private func groupHeader(
        _ group: CountryGroup,
        tracksScrollOffset: Bool = false
    ) -> some View {
        HStack(spacing: 6) {
            if let icon = groupIcon(for: group.code) {
                Text(icon)
            }
            Text(group.name)
            Text("\(group.cities.count)")
                .font(.caption2.weight(.medium))
                .foregroundColor(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color(.systemGray5))
                .clipShape(Capsule())
        }
        .font(.footnote.weight(.semibold))
        .foregroundColor(.secondary)
        .textCase(nil)
        .background {
            if tracksScrollOffset {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: CityScrollOffsetKey.self,
                        value: proxy.frame(in: .named("citySearchList")).minY
                    )
                }
            }
        }
    }

    private func usageHeader(
        title: String,
        systemImage: String
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .foregroundColor(.orange)
            Text(title)
        }
        .font(.footnote.weight(.semibold))
        .foregroundColor(.secondary)
        .textCase(nil)
    }

    private func usageCountryName(for countryCode: String) -> String? {
        guard !countryCode.isEmpty else { return nil }
        let name = CountryDisplay.name(for: countryCode)
        return name.isEmpty ? nil : name
    }

    /// 分组头图标：热门无图标，极地分组用主题图标，国家分组用国旗
    private func groupIcon(for code: String) -> String? {
        switch code {
        case "hot": return nil
        case "arctic": return "❄️"
        case "antarctica": return "🐧"
        default: return flagEmoji(for: code)
        }
    }

    // MARK: - 城市行

    private func savedCityRow(_ city: CityRecordSnapshot) -> some View {
        let primaryName = CityDisplay.primaryName(
            cityName: city.cityName,
            cityEn: city.cityEn,
            customName: city.customName
        )
        let secondaryName = CityDisplay.secondaryName(
            cityName: city.cityName,
            cityEn: city.cityEn,
            customName: city.customName
        )

        return Button {
            onSavedCitySelected?(city)
        } label: {
            HStack(spacing: 12) {
                Text(flagEmoji(for: city.country))
                    .font(.system(size: 26))
                    .frame(width: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(primaryName)
                        .font(.body.weight(.medium))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if let secondaryName, !secondaryName.isEmpty {
                        Text(secondaryName)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 8)

                Text(utcOffsetText(for: city.timezoneId))
                    .font(.caption.weight(.medium))
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onSavedCitySelected == nil)
        .accessibilityHint(String(localized: "city.hint.select"))
        .listRowBackground(Color(.secondarySystemGroupedBackground))
    }

    private func cityRow(
        _ city: CitySuggestion,
        countryName: String?,
        regionName: String? = nil
    ) -> some View {
        let isFavorite = viewModel.isFavorite(city)

        return HStack(spacing: 6) {
            Button(action: {
                onCitySelected(city)
            }) {
                HStack(spacing: 12) {
                    Text(flagEmoji(for: city.country))
                        .font(.system(size: 26))
                        .frame(width: 36)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(CityDisplay.primaryName(
                                cityName: city.cityName,
                                cityEn: city.cityEn
                            ))
                            .font(.body.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                            dstBadge(dstStatus(for: city.timezoneId))
                        }
                        if let sub = subtitle(
                            for: city,
                            countryName: countryName,
                            regionName: regionName
                        ), !sub.isEmpty {
                            Text(sub)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Spacer()

                    Text(utcOffsetText(for: city.timezoneId))
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                        .monospacedDigit()

                    if showAddButton {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.accentColor))
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(String(localized: showAddButton ? "city.hint.add" : "city.hint.select"))

            Button {
                viewModel.toggleFavorite(city)
            } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(isFavorite ? .orange : .secondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                String(
                    localized: isFavorite
                        ? "city.usage.favorite.remove"
                        : "city.usage.favorite.add"
                )
            )
        }
        .listRowBackground(Color(.secondarySystemGroupedBackground))
        .contextMenu {
            Button {
                viewModel.toggleFavorite(city)
            } label: {
                Label(
                    String(
                        localized: isFavorite
                            ? "city.usage.favorite.remove"
                            : "city.usage.favorite.add"
                    ),
                    systemImage: isFavorite ? "star.slash" : "star"
                )
            }
        }
    }

    /// 副标题：搜索时附加地区名和国家名，避免同名城市混淆。
    private func subtitle(
        for city: CitySuggestion,
        countryName: String?,
        regionName: String?
    ) -> String? {
        var parts: [String] = []
        if let secondary = CityDisplay.secondaryName(
            cityName: city.cityName,
            cityEn: city.cityEn
        ), !secondary.isEmpty {
            parts.append(secondary)
        }
        if let regionName, !regionName.isEmpty, !parts.contains(regionName) {
            parts.append(regionName)
        }
        if let countryName, !countryName.isEmpty, !parts.contains(countryName) {
            parts.append(countryName)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - 搜索栏

    private func searchBar(usesExpandedSearchBar: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(usesExpandedSearchBar ? .body.weight(.medium) : .subheadline)
                .foregroundColor(.secondary)
            TextField(String(localized: "city.search.placeholder"), text: $searchText)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("city.search.field")
                .accessibilityLabel(String(localized: "city.search.placeholder"))
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(usesExpandedSearchBar ? .body : .subheadline)
                        .foregroundColor(.secondary)
                }
                .accessibilityLabel(String(localized: "common.clear"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: usesExpandedSearchBar ? 52 : nil)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(
            RoundedRectangle(
                cornerRadius: usesExpandedSearchBar ? 12 : 10,
                style: .continuous
            )
        )
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color(.systemGroupedBackground))
    }

    // MARK: - 无结果

    private var noResultsSection: some View {
        Section {
            VStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundColor(.white)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(Color(.systemGray4)))
                Text(String(localized: "city.no.results"))
                    .font(.headline)
                Text(String(localized: "city.try.different"))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
            .multilineTextAlignment(.center)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - 时区偏移

    private func utcOffsetText(for timezoneId: String) -> String {
        guard let timeZone = TimeZone(identifier: timezoneId) else { return "" }
        let seconds = timeZone.secondsFromGMT()
        let hours = seconds / 3600
        let minutes = abs(seconds % 3600) / 60
        if minutes == 0 {
            return String(format: "UTC%+d", hours)
        }
        return String(format: "UTC%+d:%02d", hours, minutes)
    }

    // MARK: - 夏令时标签

    private func dstStatus(for timezoneId: String) -> String? {
        TimezoneService.shared.getDSTStatus(timezoneId: timezoneId)
    }

    /// 夏令时胶囊标签
    @ViewBuilder
    private func dstBadge(_ status: String?) -> some View {
        if let status {
            Text(status)
                .font(.caption2)
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .background(Color.blue.opacity(0.15))
                .foregroundColor(.blue)
                .cornerRadius(3)
        }
    }

    // MARK: - 国旗 Emoji

    private func flagEmoji(for countryCode: String) -> String {
        let base: UInt32 = 127397
        return countryCode
            .uppercased()
            .unicodeScalars
            .compactMap { UnicodeScalar(base + $0.value) }
            .reduce(into: "") { result, scalar in
                result.unicodeScalars.append(scalar)
            }
    }
}

private struct CityScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
