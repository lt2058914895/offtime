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

    func testSharedPageWidths() {
        XCTAssertEqual(AppPageWidth.content, 960)
    }

    func testMeetingDateWindowLayoutAdaptsByWidthClass() {
        let compact = MeetingDateWindowLayout(
            widthClass: .compact,
            usesTabletLayout: true
        )
        XCTAssertEqual(compact.cardWidth, 44)
        XCTAssertEqual(compact.cardSpacing, 4)

        let regular = MeetingDateWindowLayout(
            widthClass: .regular,
            usesTabletLayout: true
        )
        XCTAssertEqual(regular.cardWidth, 68)
        XCTAssertEqual(regular.cardSpacing, 8)

        let wide = MeetingDateWindowLayout(
            widthClass: .wide,
            usesTabletLayout: true
        )
        XCTAssertEqual(wide.cardWidth, 72)
        XCTAssertEqual(wide.cardSpacing, 8)

        let compactPhone = MeetingDateWindowLayout(
            widthClass: .compact,
            usesTabletLayout: false
        )
        XCTAssertEqual(compactPhone.cardWidth, 50)
        XCTAssertEqual(compactPhone.cardSpacing, 4)

        let widePhone = MeetingDateWindowLayout(
            widthClass: .wide,
            usesTabletLayout: false
        )
        XCTAssertEqual(widePhone.cardWidth, 50)
        XCTAssertEqual(widePhone.cardSpacing, 4)
    }

    func testWideMeetingDateWindowScrollsWithExpandedCards() {
        let layout = MeetingDateWindowLayout(
            widthClass: .wide,
            usesTabletLayout: true
        )
        let rowWidth = 14 * layout.cardWidth + 13 * layout.cardSpacing
        let availableWidth = AppPageWidth.content - 64

        XCTAssertGreaterThan(rowWidth, availableWidth)
    }
}
