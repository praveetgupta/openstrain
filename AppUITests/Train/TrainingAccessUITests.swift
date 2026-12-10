import XCTest

final class TrainingAccessUITests: XCTestCase {
    @MainActor
    func testMuscleViewsAndProgressionSuggestionsOpenDirectly() {
        let app = XCUIApplication()
        app.launchArguments = ["-openstrain-in-memory"]
        app.launch()

        TrainFlow.logWorkoutAndOpenSummary(app: app)
        XCTAssertTrue(app.staticTexts["Chest"].waitForExistence(timeout: 5))
        let nextTime = app.staticTexts["Next time"]
        for _ in 0..<6 where !nextTime.exists { app.swipeUp() }
        XCTAssertTrue(nextTime.exists)
        TrainFlow.closeSummary(app: app)

        app.buttons["train.muscles"].tap()
        XCTAssertTrue(app.staticTexts["Effective sets, last 7 days"].waitForExistence(timeout: 5))
        app.buttons["Freshness"].tap()
        XCTAssertTrue(app.staticTexts["How ready each muscle looks"].waitForExistence(timeout: 5))
    }
}
