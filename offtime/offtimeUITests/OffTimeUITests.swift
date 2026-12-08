import XCTest

final class OffTimeUITests: XCTestCase {
    func testShowsMainTabs() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "YES"]
        app.launch()

        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.tabBars.buttons.count, 4)
    }

    func testCitySearchFieldCanFocusAndAcceptInput() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "YES"]
        app.launch()

        let addCityButton = app.buttons["clock.addCity"]
        XCTAssertTrue(addCityButton.waitForExistence(timeout: 5))
        addCityButton.tap()

        let searchField = app.textFields["city.search.field"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        searchField.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        searchField.typeText("L")
        XCTAssertEqual(searchField.value as? String, "L")
    }

    func testMeetingDateAndDurationAreVisible() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "YES"]
        app.launch()

        let meetingTab = app.tabBars.buttons.element(boundBy: 2)
        XCTAssertTrue(meetingTab.waitForExistence(timeout: 5))
        meetingTab.tap()

        XCTAssertTrue(app.staticTexts["meeting.settings.date"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["meeting.settings.duration"].exists)
    }
}
