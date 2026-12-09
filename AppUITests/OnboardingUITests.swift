import XCTest

/// First launch: welcome, profile with a rejected and an accepted value, then a data choice.
final class OnboardingUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testOnboardingProfileAndSampleData() {
        let app = XCUIApplication()
        app.launchArguments = ["-openstrain-in-memory", "-openstrain-onboarding"]
        app.launch()

        let start = app.buttons["onboarding.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["onboarding.sampleData"].exists)
        attach("40-onboarding-welcome")
        start.tap()

        let birthYear = app.textFields["profile.birthYear"]
        XCTAssertTrue(birthYear.waitForExistence(timeout: 5))
        birthYear.tap()
        birthYear.typeText("1800")
        app.buttons["onboarding.profileContinue"].tap()
        XCTAssertTrue(app.staticTexts["onboarding.message"].waitForExistence(timeout: 5), "an impossible birth year was accepted")

        // The text is right-aligned: a tap near the right edge puts the cursor after the last digit.
        birthYear.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        birthYear.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "1994")
        XCTAssertEqual(birthYear.value as? String, "1994")
        attach("41-onboarding-profile")
        app.buttons["onboarding.profileContinue"].tap()

        let sample = app.buttons["onboarding.dataSample"]
        XCTAssertTrue(sample.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["onboarding.manual"].exists)
        attach("42-onboarding-data")
        sample.tap()

        XCTAssertTrue(app.buttons["today.recovery"].waitForExistence(timeout: 40), "Today did not appear after onboarding")
        XCTAssertTrue(app.staticTexts["Sample data"].exists)

        // The birth year reached the stored profile.
        app.tabBars.firstMatch.buttons["Settings"].tap()
        let profileRow = app.buttons["settings.profile"]
        var swipes = 0
        while !(profileRow.exists && profileRow.isHittable), swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        profileRow.tap()
        let stored = app.textFields["profile.birthYear"]
        XCTAssertTrue(stored.waitForExistence(timeout: 5))
        XCTAssertEqual(stored.value as? String, "1994")
        attach("43-settings-profile")
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
