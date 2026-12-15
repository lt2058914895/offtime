import XCTest
@testable import offtime

/// 城市目录完整性校验：唯一性、国家码、时区合法性。
/// 唯一性判定使用 CityIdentity 身份键（规范化英文名 + IANA 时区），而非中文名。
final class CityCatalogTests: XCTestCase {
    private var cities: [CitySuggestion] = []

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "cities", withExtension: "json"))
        let data = try Data(contentsOf: url)
        cities = try JSONDecoder().decode([CitySuggestion].self, from: data)
    }

    func testCatalogHasAtLeastThreeThousandCities() {
        XCTAssertGreaterThanOrEqual(cities.count, 3030)
    }

    func testManualSupplementContainsExpectedCities() {
        let expected: Set<String> = [
            "Faisalabad",
            "Gazipur",
            "South Tangerang",
            "Faridabad",
            "Guarulhos",
            "Saitama",
            "Bannu",
            "Nizhny Novgorod",
            "Kalyan",
            "Shubra El Kheima",
            "Matola",
            "Dhanbad",
            "Krasnoyarsk",
            "Ciudad Nezahualcóyotl",
            "Goyang",
            "Voronezh",
            "Howrah",
            "Khartoum North",
            "Solapur",
            "Salé",
            "Hubballi",
            "Taiz",
            "Seongnam",
            "Bahawalpur",
            "Natal",
            "Bhubaneswar",
            "Sulaymaniyah",
            "Pasig City",
            "Cheongju",
            "Bucheon",
        ]
        let actual = Set(cities.map(\.cityEn))
        let missing = expected.subtracting(actual)
        XCTAssertTrue(missing.isEmpty, "人工补录城市缺失: \(missing)")
    }

    func testChinaRegionCatalogIsNotExpanded() {
        let chinaRegionCodes: Set<String> = ["CN", "HK", "MO", "TW"]
        let count = cities.filter { chinaRegionCodes.contains($0.country) }.count
        XCTAssertEqual(count, 345, "新增城市不得包含中国及中国特别行政区/地区")
    }

    func testUniqueIDs() {
        let ids = cities.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "城市 id 必须唯一")
    }

    func testUniqueIdentityKey() {
        let keys = cities.map { CityIdentity.key(cityEn: $0.cityEn, timezoneId: $0.timezoneId) }
        let duplicates = keys.duplicates()
        XCTAssertTrue(duplicates.isEmpty, "身份键重复: \(duplicates)")
    }

    func testUniqueNormalizedNamePerCountry() {
        let keys = cities.map { "\(CityIdentity.normalizedEnglishName($0.cityEn))|\($0.country)" }
        let duplicates = keys.duplicates()
        XCTAssertTrue(duplicates.isEmpty, "同国家英文名重复: \(duplicates)")
    }

    func testValidCountryCodes() {
        let valid = Set(Locale.Region.isoRegions.map(\.identifier))
        let bad = cities.filter { !valid.contains($0.country) }.map(\.cityName)
        XCTAssertTrue(bad.isEmpty, "非法国家码: \(bad)")
    }

    func testValidTimezones() {
        // knownTimeZoneIdentifiers 只包含 canonical ID，会漏掉 Asia/Kolkata 这类
        // 仍被 TimeZone(identifier:) 正常解析的合法别名。
        let bad = cities.filter { TimeZone(identifier: $0.timezoneId) == nil }.map(\.cityName)
        XCTAssertTrue(bad.isEmpty, "非法时区: \(bad)")
    }

    func testNonEmptyNames() {
        let bad = cities.filter { $0.cityName.isEmpty || $0.cityEn.isEmpty }.map(\.id)
        XCTAssertTrue(bad.isEmpty, "存在空名称: \(bad)")
    }

    func testOptionalSearchMetadataIsWellFormed() {
        let missingPinyin = cities.filter { ($0.pinyin ?? "").isEmpty }.map(\.id)
        XCTAssertTrue(missingPinyin.isEmpty, "缺少预生成拼音: \(missingPinyin.prefix(10))")

        for city in cities {
            if let regionName = city.regionName {
                XCTAssertFalse(regionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let regionEn = city.regionEn {
                XCTAssertFalse(regionEn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let aliases = city.aliases {
                XCTAssertFalse(aliases.isEmpty, "别名数组不应为空: \(city.cityEn)")
                XCTAssertTrue(
                    aliases.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
                    "别名不能为空字符串: \(city.cityEn)"
                )
            }
        }

        XCTAssertGreaterThanOrEqual(
            cities.filter { $0.regionName != nil }.count,
            600
        )
        XCTAssertGreaterThanOrEqual(
            cities.filter { $0.aliases != nil }.count,
            700
        )
    }

    @MainActor
    func testMatchCityByNameDisambiguatesSharedTimezone() {
        let shanghai = CityService.matchCity(cityName: "上海", timezoneId: "Asia/Shanghai")
        let beijing = CityService.matchCity(cityName: "北京", timezoneId: "Asia/Shanghai")

        XCTAssertEqual(shanghai.en, "Shanghai")
        XCTAssertEqual(beijing.en, "Beijing")
    }
}

private extension Array where Element: Hashable {
    func duplicates() -> [Element] {
        var seen = Set<Element>()
        var result: [Element] = []
        for item in self {
            if seen.contains(item) {
                result.append(item)
            } else {
                seen.insert(item)
            }
        }
        return result
    }
}
