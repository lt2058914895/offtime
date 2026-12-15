import XCTest
@testable import offtime

@MainActor
final class AdaptiveLayoutTests: XCTestCase {
    func testWidthClassThresholds() {
        XCTAssertEqual(AppWidthClass(width: 0), .compact)
        XCTAssertEqual(AppWidthClass(width: 599), .compact)
        XCTAssertEqual(AppWidthClass(width: 600), .regular)
        XCTAssertEqual(AppWidthClass(width: 899), .regular)
        XCTAssertEqual(AppWidthClass(width: 900), .wide)
    }

    func testWidthClassCapabilities() {
        XCTAssertFalse(AppWidthClass.compact.isRegularOrWide)
        XCTAssertFalse(AppWidthClass.compact.isWide)
        XCTAssertTrue(AppWidthClass.regular.isRegularOrWide)
        XCTAssertFalse(AppWidthClass.regular.isWide)
        XCTAssertTrue(AppWidthClass.wide.isRegularOrWide)
        XCTAssertTrue(AppWidthClass.wide.isWide)
    }
}
