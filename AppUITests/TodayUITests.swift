import XCTest

/// Sample data → Today → each detail screen. Screenshots are kept as attachments.
final class TodayUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testTodayAndDetailScreensWithSampleData() {
        let app = XCUIApplication()
        app.launchArguments = ["-openstrain-in-memory"]
        app.launch()

        // Empty state first, then the demo button.
        let trySample = app.buttons["today.trySampleData"]
        XCTAssertTrue(trySample.waitForExistence(timeout: 10))
        attach("20-today-empty")
        trySample.tap()

        let recovery = app.buttons["today.recovery"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 30), "Today did not load after seeding sample data")
        XCTAssertTrue(app.staticTexts["today.coach"].exists)
        XCTAssertTrue(app.staticTexts["Sample data"].exists)
        attach("21-today")

        recovery.tap()
        let method = app.buttons["recovery.method"]
        XCTAssertTrue(method.waitForExistence(timeout: 20))
        attach("22-recovery")
        method.tap()
        XCTAssertTrue(app.staticTexts["Tonight's inputs"].waitForExistence(timeout: 5))
        attach("23-recovery-method")
        app.buttons["Done"].tap()
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons["today.strain"].tap()
        XCTAssertTrue(app.staticTexts["Time in zones"].waitForExistence(timeout: 20))
        attach("24-strain")
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons["today.sleep"].tap()
        XCTAssertTrue(app.staticTexts["Sleep need"].waitForExistence(timeout: 20))
        attach("25-sleep")
        app.navigationBars.buttons.firstMatch.tap()

        app.tabBars.firstMatch.buttons["Trends"].tap()
        app.buttons["trends.healthMonitor"].tap()
        XCTAssertTrue(app.staticTexts["Heart rate variability"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Resting heart rate"].exists)
        attach("26-health-monitor")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["trends.scores"].tap()
        XCTAssertTrue(app.staticTexts["Day strain"].waitForExistence(timeout: 20))
        attach("27-score-trends")
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
