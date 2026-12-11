import Foundation
import Combine

private nonisolated struct CitySearchRecord: Sendable {
    let city: CitySuggestion
    let countryDisplayName: String
    let cityNameKey: String
    let cityEnglishKey: String
    let countryCodeKey: String
    let countryDisplayKey: String
    let countryEnglishKey: String
}

private nonisolated struct CountrySearchRecord: Sendable {
    let match: CityPickerViewModel.CountryMatch
    let codeKey: String
    let displayNameKey: String
    let englishNameKey: String
    let pinyinKey: String
}

private nonisolated struct CitySearchOutput: Sendable {
    let results: [CityPickerViewModel.SearchResultCity]
    let countries: [CityPickerViewModel.CountryMatch]
}

private nonisolated struct CitySearchIndex: Sendable {
    let records: [CitySearchRecord]
    let countries: [CountrySearchRecord]

    static let empty = CitySearchIndex(records: [], countries: [])

    func search(query: String) -> CitySearchOutput {
        let lowerQuery = query.lowercased()

        let matchedCountries = countries.compactMap { record -> CityPickerViewModel.CountryMatch? in
            let hit = record.codeKey.contains(lowerQuery)
                || record.displayNameKey.contains(lowerQuery)
                || record.englishNameKey.contains(lowerQuery)
                || (!record.pinyinKey.isEmpty && record.pinyinKey.contains(lowerQuery))
            return hit ? record.match : nil
        }

        var matchedRecords = records.filter { record in
            record.cityNameKey.contains(lowerQuery)
                || record.cityEnglishKey.contains(lowerQuery)
                || record.countryCodeKey.contains(lowerQuery)
                || record.countryDisplayKey.contains(lowerQuery)
                || record.countryEnglishKey.contains(lowerQuery)
        }

        if matchedRecords.isEmpty {
            let threshold = max(1, lowerQuery.count / 2)
            matchedRecords = records.filter { record in
                let nameDistance = lowerQuery.levenshteinDistance(to: record.cityNameKey)
                let englishDistance = lowerQuery.levenshteinDistance(to: record.cityEnglishKey)
                return min(nameDistance, englishDistance) <= threshold
            }
        }

        let results = matchedRecords
            .map {
                CityPickerViewModel.SearchResultCity(
                    city: $0.city,
                    countryName: $0.countryDisplayName
                )
            }
            .sorted {
                $0.city.cityName.localizedStandardCompare($1.city.cityName) == .orderedAscending
            }
        let englishNameByCode = Dictionary(
            uniqueKeysWithValues: countries.map { ($0.match.code, $0.englishNameKey) }
        )
        let sortedCountries = matchedCountries.sorted {
            (englishNameByCode[$0.code] ?? "")
                < (englishNameByCode[$1.code] ?? "")
        }
        return CitySearchOutput(results: results, countries: sortedCountries)
    }
}

private nonisolated struct CityCatalogSnapshot: Sendable {
    let groups: [CountryGroup]
    let indexLetters: [String]
    let searchIndex: CitySearchIndex
}

private nonisolated enum CityPickerCatalogBuilder {
    static let englishLocale = Locale(identifier: "en_US")

    static func displayLocale(localeIdentifier: String) -> Locale {
        localeIdentifier.hasPrefix("zh")
            ? Locale(identifier: "zh_CN")
            : Locale(identifier: "en_US")
    }

    static func build(cities: [CitySuggestion], localeIdentifier: String) -> CityCatalogSnapshot {
        let displayLocale = displayLocale(localeIdentifier: localeIdentifier)
        let usesChinese = localeIdentifier.hasPrefix("zh")
        var countryNames: [String: String] = [:]
        var countryEnglishNames: [String: String] = [:]
        var countryPinyin: [String: String] = [:]

        for city in cities where countryNames[city.country] == nil {
            let localizedName = displayLocale.localizedString(forRegionCode: city.country) ?? city.country
            let englishName = englishLocale.localizedString(forRegionCode: city.country) ?? city.country
            let displayName = usesChinese && localizedName != englishName
                ? "\(localizedName) \(englishName)"
                : localizedName
            countryNames[city.country] = displayName
            countryEnglishNames[city.country] = englishName
            countryPinyin[city.country] = usesChinese ? pinyin(of: displayName) : ""
        }

        let hot = cities.filter { $0.continent == "hot" }
        let arctic = cities.filter { $0.continent == "arctic" }
        let antarctica = cities.filter { $0.continent == "antarctica" }
        let rest = cities.filter {
            $0.continent != "hot" && $0.continent != "arctic" && $0.continent != "antarctica"
        }
        let groupedRest = Dictionary(grouping: rest, by: \.country)

        var groups = groupedRest.compactMap { code, items in
            CountryGroup(
                code: code,
                name: countryNames[code] ?? code,
                indexLetter: indexLetter(for: countryEnglishNames[code] ?? code),
                cities: items.sorted {
                    $0.cityName.localizedStandardCompare($1.cityName) == .orderedAscending
                }
            )
        }
        groups.sort {
            (countryEnglishNames[$0.code] ?? $0.code).lowercased()
                < (countryEnglishNames[$1.code] ?? $1.code).lowercased()
        }
        let indexLetters = NSOrderedSet(array: groups.map(\.indexLetter)).array as? [String] ?? []

        var specialGroups: [CountryGroup] = []
        if !arctic.isEmpty {
            specialGroups.append(
                CountryGroup(
                    code: "arctic",
                    name: String(localized: "continent.arctic"),
                    indexLetter: "★",
                    cities: arctic.sorted {
                        $0.cityName.localizedStandardCompare($1.cityName) == .orderedAscending
                    }
                )
            )
        }
        if !antarctica.isEmpty {
            specialGroups.append(
                CountryGroup(
                    code: "antarctica",
                    name: String(localized: "continent.antarctica"),
                    indexLetter: "★",
                    cities: antarctica.sorted {
                        $0.cityName.localizedStandardCompare($1.cityName) == .orderedAscending
                    }
                )
            )
        }
        if !hot.isEmpty {
            specialGroups.insert(
                CountryGroup(
                    code: "hot",
                    name: String(localized: "continent.hot"),
                    indexLetter: "★",
                    cities: hot
                ),
                at: 0
            )
        }

        let countryMatchesByCode = groupedRest.map { code, items in
            CountrySearchRecord(
                match: CityPickerViewModel.CountryMatch(
                    code: code,
                    name: countryNames[code] ?? code,
                    cities: items
                ),
                codeKey: code.lowercased(),
                displayNameKey: (countryNames[code] ?? code).lowercased(),
                englishNameKey: (countryEnglishNames[code] ?? code).lowercased(),
                pinyinKey: countryPinyin[code] ?? ""
            )
        }

        let searchRecords = cities.map { city in
            CitySearchRecord(
                city: city,
                countryDisplayName: countryNames[city.country] ?? city.country,
                cityNameKey: city.cityName.lowercased(),
                cityEnglishKey: city.cityEn.lowercased(),
                countryCodeKey: city.country.lowercased(),
                countryDisplayKey: (countryNames[city.country] ?? city.country).lowercased(),
                countryEnglishKey: (countryEnglishNames[city.country] ?? city.country).lowercased()
            )
        }

        return CityCatalogSnapshot(
            groups: specialGroups + groups,
            indexLetters: indexLetters,
            searchIndex: CitySearchIndex(
                records: searchRecords,
                countries: countryMatchesByCode
            )
        )
    }

    private static func indexLetter(for countryName: String) -> String {
        guard let first = countryName.lowercased().first else { return "#" }
        let letter = String(first).uppercased()
        return letter.range(of: "[A-Z]", options: .regularExpression) != nil ? letter : "#"
    }

    private static func pinyin(of text: String) -> String {
        var result = text.lowercased()
        if text.range(of: "\\p{Han}", options: .regularExpression) != nil {
            let mutable = NSMutableString(string: text) as CFMutableString
            if CFStringTransform(mutable, nil, kCFStringTransformToLatin, false) {
                CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
                result = (mutable as String).lowercased().filter { !$0.isWhitespace }
            }
        }
        return result
    }
}

@MainActor
final class CityPickerViewModel: ObservableObject {
    @Published var searchText = "" {
        didSet {
            guard oldValue != searchText else { return }
            scheduleSearch()
        }
    }
    @Published var cityGroups: [CountryGroup] = []
    @Published var searchResults: [SearchResultCity] = []
    @Published var indexLetters: [String] = []
    @Published var matchedCountries: [CountryMatch] = []
    @Published var selectedCountry: CountryMatch?
    @Published var selectedCountryCities: [CitySuggestion] = []
    @Published var addedCityKeys: Set<String> = []
    @Published var viewState: ViewState = .loading
    @Published var errorMessage: String?
    @Published private(set) var isSearchPending = false

    /// 搜索结果条目：城市 + 所属国家名（用于副标题消歧）
    nonisolated struct SearchResultCity: Identifiable, Sendable {
        let city: CitySuggestion
        let countryName: String
        var id: String { city.id }
    }

    /// 国家匹配结果：搜索时优先展示，点击后查看该国全部城市
    nonisolated struct CountryMatch: Identifiable, Sendable {
        let code: String
        let name: String
        let cities: [CitySuggestion]
        var id: String { code }
    }

    private let currentCityName: String?
    private let currentCityEn: String?
    private let currentTimezoneId: String?

    private var browseGroups: [CountryGroup] = []
    private var browseIndexLetters: [String] = []
    private var searchIndex = CitySearchIndex.empty
    private var searchTask: Task<Void, Never>?
    private var searchRevision = 0

    private struct CatalogCache {
        let localeIdentifier: String
        let snapshot: CityCatalogSnapshot
    }

    private static var catalogCache: CatalogCache?
    private(set) var hasPrepared = false

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(
        currentCityName: String? = nil,
        currentCityEn: String? = nil,
        currentTimezoneId: String? = nil
    ) {
        self.currentCityName = currentCityName
        self.currentCityEn = currentCityEn
        self.currentTimezoneId = currentTimezoneId
    }

    func prepare() async {
        guard !hasPrepared else { return }
        hasPrepared = true
        await loadCities()
    }

    // MARK: - Load Cities from JSON

    private func loadCities() async {
        viewState = .loading

        let loadedCities = await Task.detached(priority: .userInitiated) {
            CityService.allCities()
        }.value
        guard let cities = loadedCities else {
            viewState = .failure(String(localized: "city.data.not.found"))
            errorMessage = String(localized: "city.data.not.found")
            return
        }

        let localeIdentifier = Bundle.main.preferredLocalizations.first ?? "zh-Hans"
        if let cache = Self.catalogCache, cache.localeIdentifier == localeIdentifier {
            applyCatalog(cache.snapshot)
        } else {
            let snapshot = await Task.detached(priority: .userInitiated) {
                CityPickerCatalogBuilder.build(
                    cities: cities,
                    localeIdentifier: localeIdentifier
                )
            }.value
            applyCatalog(snapshot)
            Self.catalogCache = CatalogCache(
                localeIdentifier: localeIdentifier,
                snapshot: snapshot
            )
        }
        cityGroups = browseGroups
        indexLetters = browseIndexLetters
        viewState = .idle
        scheduleSearch(delayMilliseconds: 0)
    }

    private func applyCatalog(_ snapshot: CityCatalogSnapshot) {
        browseGroups = snapshot.groups
        browseIndexLetters = snapshot.indexLetters
        searchIndex = snapshot.searchIndex
    }

    // MARK: - 搜索

    private func scheduleSearch(delayMilliseconds: UInt64 = 120) {
        searchTask?.cancel()
        searchRevision += 1
        let revision = searchRevision
        let query = searchText
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty else {
            isSearchPending = false
            cityGroups = browseGroups
            indexLetters = browseIndexLetters
            searchResults = []
            matchedCountries = []
            selectedCountry = nil
            selectedCountryCities = []
            return
        }

        guard !searchIndex.records.isEmpty else {
            isSearchPending = false
            return
        }

        isSearchPending = true
        searchTask = Task { [weak self] in
            if delayMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(delayMilliseconds))
            }
            guard !Task.isCancelled, let self, self.searchRevision == revision else {
                return
            }

            if let selected = self.selectedCountry, trimmed == selected.name {
                self.matchedCountries = []
                self.searchResults = self.selectedCountryCities.map {
                    SearchResultCity(city: $0, countryName: selected.name)
                }
                self.cityGroups = []
                self.isSearchPending = false
                return
            }

            self.selectedCountry = nil
            self.selectedCountryCities = []

            let index = self.searchIndex
            let output = await Task.detached(priority: .userInitiated) {
                index.search(query: trimmed)
            }.value

            guard !Task.isCancelled, self.searchRevision == revision else { return }
            self.searchResults = output.results
            self.matchedCountries = output.countries
            self.cityGroups = []
            self.isSearchPending = false
        }
    }

    // MARK: - 选中国家

    /// 进入国家视图：展示该国全部城市
    func selectCountry(_ match: CountryMatch) {
        selectedCountry = match
        selectedCountryCities = match.cities.sorted {
            $0.cityName.localizedStandardCompare($1.cityName) == .orderedAscending
        }
        searchText = match.name
    }


    // MARK: - 已添加城市标记

    func syncAddedCities(_ cities: [CityRecordSnapshot]) {
        addedCityKeys = Set(cities.map {
            CityIdentity.key(cityEn: $0.cityEn, timezoneId: $0.timezoneId)
        })
    }

    // MARK: - City Exists Check

    func isCurrentCity(_ city: CitySuggestion) -> Bool {
        guard currentCityName != nil || currentCityEn != nil else {
            return false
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

    func checkCityExists(cityEn: String, timezoneId: String) -> Bool {
        let key = CityIdentity.key(cityEn: cityEn, timezoneId: timezoneId)
        return addedCityKeys.contains(key)
    }
    
    func dismissError() {
        errorMessage = nil
    }
}
