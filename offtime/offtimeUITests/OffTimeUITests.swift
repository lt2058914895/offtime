import XCTest

final class OffTimeUITests: XCTestCase {
    func testOnboardingShowsFeaturesThenCityStep() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "NO"]
        app.launch()

        let nextButton = app.buttons["onboarding.next"]
        XCTAssertTrue(nextButton.waitForExistence(timeout: 5))

        nextButton.tap()

        let featuresTitle = app.staticTexts["onboarding.features.title"]
        XCTAssertTrue(featuresTitle.waitForExistence(timeout: 3))

        nextButton.tap()

        let citiesTitle = app.staticTexts["onboarding.cities.title"]
        XCTAssertTrue(citiesTitle.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["onboarding.start"].exists)
    }

    func testShowsMainTabs() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "YES"]
        app.launch()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        XCTAssertEqual(tabBar.buttons.count, 4)
        XCTAssertTrue(tabBar.buttons.element(boundBy: 0).isSelected)
    }

    func testCanSwitchAcrossAllTabsRepeatedly() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "YES"]
        app.launch()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))

        tabBar.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.navigationBars["时区转换"].waitForExistence(timeout: 3))

        tabBar.buttons.element(boundBy: 2).tap()
        XCTAssertTrue(app.staticTexts["meeting.settings.date"].waitForExistence(timeout: 3))

        tabBar.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["世界时钟"].waitForExistence(timeout: 3))
        XCTAssertTrue(tabBar.buttons.element(boundBy: 0).isSelected)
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

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        let meetingTab = tabBar.buttons.element(boundBy: 2)
        XCTAssertTrue(meetingTab.waitForExistence(timeout: 5))
        meetingTab.tap()

        XCTAssertTrue(app.staticTexts["meeting.settings.date"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["meeting.settings.duration"].exists)
    }

    func testThemePickerUsesBottomActionSheet() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "YES"]
        app.launch()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        let settingsTab = tabBar.buttons.element(boundBy: 3)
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
