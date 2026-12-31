import Foundation
import XCTest
@testable import offtime

final class CloudDataSyncPayloadsTests: XCTestCase {
    func testMergeUsesNewerTimestamp() {
        let id = UUID()
        let older = version(
            id: id,
            updatedAt: Date(timeIntervalSince1970: 100),
            fingerprint: "a"
        )
        let newer = version(
            id: id,
            updatedAt: Date(timeIntervalSince1970: 101),
            fingerprint: "b"
        )

        XCTAssertEqual(
            CloudDataSyncMergeDecision.resolve(local: older, remote: newer),
            .useRemote
        )
        XCTAssertEqual(
            CloudDataSyncMergeDecision.resolve(local: newer, remote: older),
            .useLocal
        )
    }

    func testMergeTieBreakConvergesOnBothDevices() {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 100)
        let left = version(id: id, updatedAt: date, fingerprint: "a")
        let right = version(id: id, updatedAt: date, fingerprint: "b")

        XCTAssertEqual(
            CloudDataSyncMergeDecision.resolve(local: left, remote: right),
            .useRemote
        )
        XCTAssertEqual(
            CloudDataSyncMergeDecision.resolve(local: right, remote: left),
            .useLocal
        )
        XCTAssertEqual(
            CloudDataSyncMergeDecision.resolve(local: left, remote: left),
            .identical
        )
    }

    func testMergeIgnoresSubMillisecondTimestampPrecision() {
        let id = UUID()
        let localDate = Date(timeIntervalSince1970: 100.1234)
        let remoteDate = Date(timeIntervalSince1970: 100.123)
        let fingerprint = "same"

        XCTAssertEqual(
            CloudDataSyncMergeDecision.resolve(
                local: version(
                    id: id,
                    updatedAt: localDate,
                    fingerprint: fingerprint
                ),
                remote: version(
                    id: id,
                    updatedAt: remoteDate,
                    fingerprint: fingerprint
                )
            ),
            .identical
        )
    }

    func testLogicalVersionOverridesDeviceClockSkew() {
        let id = UUID()
        let localOlderWallClock = CloudDataSyncVersion(
            entityType: .city,
            entityID: id,
            updatedAt: Date(timeIntervalSince1970: 100),
            fingerprint: "old",
            isDeleted: false,
            logicalVersion: 5
        )
        let remoteNewerWallClock = CloudDataSyncVersion(
            entityType: .city,
            entityID: id,
            updatedAt: Date(timeIntervalSince1970: 1_000),
            fingerprint: "older-logic",
            isDeleted: false,
            logicalVersion: 3
        )

        XCTAssertEqual(
            CloudDataSyncMergeDecision.resolve(
                local: localOlderWallClock,
                remote: remoteNewerWallClock
            ),
            .useLocal
        )
    }

    func testFingerprintChangesWithContentAndDeletionState() {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 100)
        let active = CloudDataSyncCodec.fingerprint(
            entityType: .city,
            entityID: id,
            updatedAt: date,
            isDeleted: false,
            payload: Data("city".utf8)
        )
        let changed = CloudDataSyncCodec.fingerprint(
            entityType: .city,
            entityID: id,
            updatedAt: date,
            isDeleted: false,
            payload: Data("city-2".utf8)
        )
        let deleted = CloudDataSyncCodec.fingerprint(
            entityType: .city,
            entityID: id,
            updatedAt: date,
            isDeleted: true,
            payload: nil
        )

        XCTAssertNotEqual(active, changed)
        XCTAssertNotEqual(active, deleted)
    }

    func testCityPayloadRoundTrip() throws {
        let payload = CloudDataSyncCityPayload(
            id: UUID(),
            cityName: "伦敦",
            cityEn: "London",
            customName: "伦敦办公室",
            timezoneId: "Europe/London",
            country: "United Kingdom",
            sortIndex: 2,
            workStartHour: 9,
            workEndHour: 18,
            localWorkStart: 8,
            localWorkEnd: 22,
            workStartMinutes: 540,
            workEndMinutes: 1080,
            localWorkStartMinutes: 480,
            localWorkEndMinutes: 1320,
            workdayMaskRaw: 31,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000.123)
        )

        let data = try CloudDataSyncCodec.encode(payload)
        let decoded = try CloudDataSyncCodec.decode(
            CloudDataSyncCityPayload.self,
            from: data
        )

        XCTAssertEqual(decoded, payload)
    }

    private func version(
        id: UUID,
        updatedAt: Date,
        fingerprint: String
    ) -> CloudDataSyncVersion {
        CloudDataSyncVersion(
            entityType: .city,
            entityID: id,
            updatedAt: updatedAt,
            fingerprint: fingerprint,
            isDeleted: false
        )
    }
}
