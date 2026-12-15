import XCTest

final class OffTimeUITests: XCTestCase {
    func testOnboardingConfiguresLocalTimeThenStarts() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "NO"]
        app.launch()

        let nextButton = app.buttons["onboarding.next"]
        XCTAssertTrue(nextButton.waitForExistence(timeout: 5))

        nextButton.tap()

        let localTimeTitle = app.staticTexts["onboarding.localTime.title"]
        XCTAssertTrue(localTimeTitle.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["onboarding.useDeviceTimezone"].exists)
        XCTAssertTrue(app.buttons["onboarding.selectCity"].exists)

        app.buttons["onboarding.useDeviceTimezone"].tap()
        app.buttons["onboarding.start"].tap()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        tabBar.buttons.element(boundBy: 3).tap()
        XCTAssertTrue(
            app.staticTexts["系统时区"].waitForExistence(timeout: 3)
        )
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
        searchField.typeText("Calgary")
        XCTAssertEqual(searchField.value as? String, "Calgary")
        let calgaryResult = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "Calgary")
        ).firstMatch
        XCTAssertTrue(
            calgaryResult.waitForExistence(timeout: 3)
        )
    }

    func testMeetingDateWindowAndSharedWindowsAreVisible() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "YES"]
        app.launch()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        let meetingTab = tabBar.buttons.element(boundBy: 2)
        XCTAssertTrue(meetingTab.waitForExistence(timeout: 5))
        XCTAssertEqual(meetingTab.label, "多城联系")
        meetingTab.tap()

        XCTAssertTrue(app.navigationBars["多城可联系时间"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["meeting.settings.date"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["meeting.windows.title"].exists)

        let mainAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        mainAttachment.name = "Meeting shared windows overview"
        mainAttachment.lifetime = .keepAlways
        add(mainAttachment)

        let firstWindow = app.buttons.matching(identifier: "meeting.window.option").firstMatch
        XCTAssertTrue(firstWindow.waitForExistence(timeout: 3))
        firstWindow.tap()
        XCTAssertTrue(app.staticTexts["选择联系时间"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["可调整"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["meeting.detail.startTime"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["meeting.detail.endTime"].exists)

        let detailAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        detailAttachment.name = "Meeting shared window details"
        detailAttachment.lifetime = .keepAlways
        add(detailAttachment)
    }

    func testEnglishMultiCityCopyIsLocalized() {
        let app = XCUIApplication()
        app.launchArguments += [
            "-onboarding_completed", "YES",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launch()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        let multiCityTab = tabBar.buttons["Multi-City"]
        XCTAssertTrue(multiCityTab.waitForExistence(timeout: 5))
        multiCityTab.tap()

        XCTAssertTrue(app.navigationBars["Multi-City Availability"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts["Choose the cities you want to contact together"]
                .waitForExistence(timeout: 3)
        )

        let firstWindow = app.buttons.matching(identifier: "meeting.window.option").firstMatch
        XCTAssertTrue(firstWindow.waitForExistence(timeout: 3))
        firstWindow.tap()
        XCTAssertTrue(app.staticTexts["Choose Contact Time"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Adjustable"].exists)
    }

    func testFrenchMultiCityCopyIsLocalized() {
        assertMultiCityCopy(
            language: "fr",
            locale: "fr_FR",
            tabLabel: "Multi-villes",
            pageTitle: "Disponibilités multi-villes",
            participantSubtitle: "Sélectionnez les villes à contacter",
            contactTimeTitle: "Choisir l’heure de contact",
            adjustableLabel: "Modifiable"
        )
    }

    func testJapaneseMultiCityCopyIsLocalized() {
        assertMultiCityCopy(
            language: "ja",
            locale: "ja_JP",
            tabLabel: "複数都市",
            pageTitle: "複数都市の連絡可能時間",
            participantSubtitle: "同時に連絡する都市を選択",
            contactTimeTitle: "連絡時間を選択",
            adjustableLabel: "調整可能"
        )
    }

    func testMeetingDateWindowScrollsAcrossFourteenDays() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "YES"]
        app.launch()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        tabBar.buttons.element(boundBy: 2).tap()

        let dateWindow = app.descendants(matching: .any)["meeting.settings.dateWindow"]
        XCTAssertTrue(dateWindow.waitForExistence(timeout: 5))
        XCTAssertEqual(dateWindow.buttons.count, 14)
        XCTAssertGreaterThan(
            app.staticTexts.matching(identifier: "meeting.participant.schedule").count,
            0
        )
        XCTAssertTrue(
            app.descendants(matching: .any)["meeting.current.status"]
                .waitForExistence(timeout: 3)
        )
        XCTAssertFalse(
            app.staticTexts["以本地时间为轴，红色为当前时刻，绿色为共同可联系时间"].exists
        )

        let windowAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        windowAttachment.name = "Meeting fourteen-day date window"
        windowAttachment.lifetime = .keepAlways
        add(windowAttachment)

        dateWindow.swipeLeft()
        XCTAssertTrue(dateWindow.buttons.element(boundBy: 13).isHittable)

        let secondWeekAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        secondWeekAttachment.name = "Meeting date window after scrolling"
        secondWeekAttachment.lifetime = .keepAlways
        add(secondWeekAttachment)
    }

    private func assertMultiCityCopy(
        language: String,
        locale: String,
        tabLabel: String,
        pageTitle: String,
        participantSubtitle: String,
        contactTimeTitle: String,
        adjustableLabel: String
    ) {
        let app = XCUIApplication()
        app.launchArguments += [
            "-onboarding_completed", "YES",
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", locale
        ]
        app.launch()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        let multiCityTab = tabBar.buttons[tabLabel]
        XCTAssertTrue(multiCityTab.waitForExistence(timeout: 5))
        multiCityTab.tap()

        XCTAssertTrue(app.navigationBars[pageTitle].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts[participantSubtitle].waitForExistence(timeout: 3)
        )

        let firstWindow = app.buttons.matching(identifier: "meeting.window.option").firstMatch
        XCTAssertTrue(firstWindow.waitForExistence(timeout: 3))
        firstWindow.tap()
        XCTAssertTrue(app.staticTexts[contactTimeTitle].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts[adjustableLabel].exists)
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

    func testSettingsVersionFooterIsVisibleAndCompact() {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "YES"]
        app.launch()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        tabBar.buttons.element(boundBy: 3).tap()

        let footer = app.staticTexts["settings.version.footer"]
        for _ in 0..<3 where !footer.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(footer.waitForExistence(timeout: 3))
        XCTAssertTrue(footer.isHittable)

        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Settings version footer"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testAdaptiveNavigationAndWideConverterLayout() {
        XCUIDevice.shared.orientation = .landscapeLeft
        addTeardownBlock {
            XCUIDevice.shared.orientation = .portrait
        }

        let app = XCUIApplication()
        app.launchArguments += ["-onboarding_completed", "YES"]
        app.launch()

        let tabBar = app.tabBars.firstMatch
        let usesSplitLayout = !tabBar.waitForExistence(timeout: 2)

        if usesSplitLayout {
            let converterSidebarButton = app.buttons["时区转换"].firstMatch
            XCTAssertTrue(converterSidebarButton.waitForExistence(timeout: 5))
            converterSidebarButton.tap()
        } else {
            tabBar.buttons.element(boundBy: 1).tap()
        }

        XCTAssertTrue(app.navigationBars["时区转换"].waitForExistence(timeout: 5))

        let sourceTitle = app.staticTexts["起点城市"].firstMatch
        let targetTitle = app.staticTexts["目标城市"].firstMatch
        XCTAssertTrue(sourceTitle.waitForExistence(timeout: 3))
        XCTAssertTrue(targetTitle.waitForExistence(timeout: 3))

        if usesSplitLayout {
            XCTAssertLessThan(sourceTitle.frame.maxX, targetTitle.frame.minX)
            XCTAssertLessThanOrEqual(targetTitle.frame.maxX, app.frame.maxX)
        }

        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = usesSplitLayout
            ? "iPad converter wide layout"
            : "iPhone converter compact layout"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
