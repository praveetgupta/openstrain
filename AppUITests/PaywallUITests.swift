import XCTest

/// Free tier against an in-memory store: a locked range opens the paywall, buying unlocks it.
final class PaywallUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testLockedRangeOpensThePaywallAndBuyingUnlocksIt() {
        let app = XCUIApplication()
        app.launchArguments = ["-openstrain-in-memory", "-openstrain-sample-data", "-openstrain-fake-store"]
        app.launch()

        XCTAssertTrue(app.buttons["today.recovery"].waitForExistence(timeout: 40))
        app.tabBars.firstMatch.buttons["Trends"].tap()
        app.buttons["trends.healthMonitor"].tap()
        XCTAssertTrue(app.staticTexts["Heart rate variability"].waitForExistence(timeout: 20))

        let locked = app.buttons["90 days (Pro)"]
        XCTAssertTrue(locked.exists, "90 days should be marked as Pro in the free tier")
        locked.tap()
        let buy = app.buttons["paywall.buy"]
        XCTAssertTrue(buy.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Unlimited history and trends"].exists)
        XCTAssertTrue(app.buttons["paywall.restore"].exists)
        attach("30-paywall")

        buy.tap()
        XCTAssertTrue(app.staticTexts["Pro is unlocked. Thank you."].waitForExistence(timeout: 10))
        attach("31-paywall-unlocked")
        app.buttons["Close"].tap()

        let unlocked = app.buttons["90 days"]
        XCTAssertTrue(unlocked.waitForExistence(timeout: 5))
        unlocked.tap()
        XCTAssertFalse(app.buttons["paywall.buy"].waitForExistence(timeout: 2))
        XCTAssertTrue(unlocked.isSelected)
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
