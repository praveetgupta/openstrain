import XCTest

/// Train steps other UI tests can reuse (the happy-path test calls `logWorkoutAndOpenSummary`).
enum TrainFlow {
    /// From any tab: opens Train, starts an empty workout, quick-logs two exercises, finishes,
    /// and leaves the app on the workout summary ("Workout saved").
    @MainActor
    static func logWorkoutAndOpenSummary(app: XCUIApplication, quickLog: String = "bench 80x8x3, rdl 100x10x3") {
        app.tabBars.firstMatch.buttons["Train"].tap()
        let start = app.buttons["train.startEmpty"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()

        let field = app.textFields["workout.quickLog"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(quickLog + "\n")

        let finish = app.buttons["workout.finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        XCTAssertTrue(finish.isEnabled)
        finish.tap()
        XCTAssertTrue(app.navigationBars["Workout saved"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Muscles worked"].exists)
    }

    /// From the workout summary: back to the Train tab, which now lists the workout.
    @MainActor
    static func closeSummary(app: XCUIApplication) {
        app.buttons["summary.done"].tap()
        XCTAssertTrue(app.staticTexts["Recent workouts"].waitForExistence(timeout: 10))
    }
}
