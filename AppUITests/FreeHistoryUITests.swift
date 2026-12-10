import XCTest

final class FreeHistoryUITests: XCTestCase {
    @MainActor
    func testSelectNinetyDaysDirectly() {
        let app = XCUIApplication()
        app.launchArguments = ["-openstrain-in-memory", "-openstrain-sample-data"]
        app.launch()

        XCTAssertTrue(app.buttons["today.recovery"].waitForExistence(timeout: 40))
        app.tabBars.firstMatch.buttons["Trends"].tap()
        app.buttons["trends.healthMonitor"].tap()
        XCTAssertTrue(app.staticTexts["Heart rate variability"].waitForExistence(timeout: 20))

        let range = app.buttons["90 days"]
        XCTAssertTrue(range.exists)
        range.tap()
        XCTAssertTrue(range.isSelected)
    }
}
