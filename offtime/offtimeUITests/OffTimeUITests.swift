import XCTest

final class OffTimeUITests: XCTestCase {
    func testShowsMainTabs() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "YES"]
        app.launch()

        XCTAssertTrue(app.buttons["mainTab.clock"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["mainTab.converter"].exists)
        XCTAssertTrue(app.buttons["mainTab.meeting"].exists)
        XCTAssertTrue(app.buttons["mainTab.settings"].exists)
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

        let meetingTab = app.buttons["mainTab.meeting"]
        XCTAssertTrue(meetingTab.waitForExistence(timeout: 5))
        meetingTab.tap()

        XCTAssertTrue(app.staticTexts["meeting.settings.date"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["meeting.settings.duration"].exists)
    }

    func testThemePickerUsesBottomActionSheet() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "YES"]
        app.launch()

        let settingsTab = app.buttons["mainTab.settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 5))
        settingsTab.tap()

        let themePicker = app.buttons["settings.themePicker"]
        XCTAssertTrue(themePicker.waitForExistence(timeout: 5))
        themePicker.tap()

        let actionSheet = app.otherElements["appActionSheet"]
        XCTAssertTrue(actionSheet.waitForExistence(timeout: 5))
        let cancelButton = app.buttons["appActionSheet.cancel"]
        XCTAssertTrue(cancelButton.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(cancelButton.frame.minY, app.frame.midY)
        cancelButton.tap()
        XCTAssertTrue(actionSheet.waitForNonExistence(timeout: 3))
    }
}
