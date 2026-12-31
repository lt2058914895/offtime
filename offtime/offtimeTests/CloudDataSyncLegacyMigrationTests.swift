import SwiftData
import XCTest
@testable import offtime

@MainActor
final class CloudDataSyncLegacyMigrationTests: XCTestCase {
    func testNormalizeLegacyTimestampsRunsOnce() throws {
        let schema = Schema(versionedSchema: AppStoreSchemaV7.self)
        let container = try ModelContainer(
            for: schema,
            configurations: [
                ModelConfiguration(
                    schema: schema,
                    isStoredInMemoryOnly: true
                )
            ]
        )
        let context = container.mainContext
        let city = CityModel(
            cityName: "伦敦",
            cityEn: "London",
            timezoneId: "Europe/London"
        )
        context.insert(city)
        try context.save()

        XCTAssertTrue(
            try CloudDataSyncLegacyMigration
                .normalizeLegacyTimestamps(in: context)
        )
        XCTAssertEqual(
            city.updatedAt,
            CloudDataSyncLegacyMigration.baselineDate
        )
        XCTAssertFalse(
            try CloudDataSyncLegacyMigration
                .normalizeLegacyTimestamps(in: context)
        )
    }
}
