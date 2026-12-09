import XCTest

/// Launches the app and walks the navigation shell. Screenshots are kept as attachments, and
/// scripts/screenshots.sh exports them from the result bundle.
final class SmokeUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testShellTabsAndProbeScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-openstrain-in-memory"]
        app.launch()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10))
        for tab in ["Today", "Train", "Trends", "Journal", "Settings"] {
            XCTAssertTrue(tabBar.buttons[tab].exists, "missing tab \(tab)")
        }
        attachScreenshot(named: "01-today")

        tabBar.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["HealthKit probe"].waitForExistence(timeout: 5))
        attachScreenshot(named: "02-settings")

        // The disclaimer is the last row of a lazily loaded list: scroll until it exists.
        let disclaimer = app.staticTexts["Not a medical device. For general wellness and fitness only. "
            + "Scores are estimates and may differ from other devices."]
        var swipes = 0
        while !disclaimer.exists, swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(disclaimer.exists)
        for _ in 0..<swipes { app.swipeDown() }

        app.buttons["HealthKit probe"].tap()
        XCTAssertTrue(app.buttons["probe.run"].waitForExistence(timeout: 5))
        attachScreenshot(named: "03-healthkit-probe")
    }

    @MainActor
    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
