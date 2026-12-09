import XCTest

/// Logs a workout from the Train tab: quick log, add an exercise from the library, tick a set,
/// finish, and see the summary and the saved workout.
final class TrainWorkoutUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testLogAWorkoutAndSeeTheHeatmap() {
        let app = XCUIApplication()
        app.launchArguments.append("-openstrain-in-memory")
        app.launch()

        app.tabBars.firstMatch.buttons["Train"].tap()
        let start = app.buttons["train.startEmpty"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        attachScreenshot(named: "train-01-home")
        start.tap()

        let finish = app.buttons["workout.finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        XCTAssertFalse(finish.isEnabled, "nothing is logged yet")

        let quickLog = app.textFields["workout.quickLog"]
        quickLog.tap()
        quickLog.typeText("bench 80x8x3, rdl 100x10x3\n")
        XCTAssertTrue(app.staticTexts["Barbell Bench Press - Medium Grip"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Romanian Deadlift"].exists)
        XCTAssertTrue(finish.isEnabled)

        app.buttons["Options for Barbell Bench Press - Medium Grip"].tap()
        app.buttons["Plate calculator"].tap()
        let plates = app.staticTexts["plates.result"]
        XCTAssertTrue(plates.waitForExistence(timeout: 5))
        XCTAssertEqual(plates.label, "1 × 25, 1 × 5")
        attachScreenshot(named: "train-07-plate-calculator")
        app.buttons["Done"].tap()

        app.buttons["workout.addExercise"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("pull ups")
        let pullups = app.buttons["picker.Pullups"]
        XCTAssertTrue(pullups.waitForExistence(timeout: 5))
        pullups.tap()
        let added = app.staticTexts["Pullups"]
        if !added.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(added.waitForExistence(timeout: 5))
        attachScreenshot(named: "train-02-active-workout")

        finish.tap()
        XCTAssertTrue(app.navigationBars["Workout saved"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Muscles worked"].exists)
        XCTAssertTrue(app.staticTexts["Chest"].waitForExistence(timeout: 5))
        attachScreenshot(named: "train-03-summary")

        app.buttons["summary.done"].tap()
        XCTAssertTrue(app.staticTexts["Recent workouts"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Records"].exists)
        attachScreenshot(named: "train-04-home-after")

        app.buttons["train.muscles"].tap()
        XCTAssertTrue(app.navigationBars["Muscles"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Effective sets, last 7 days"].waitForExistence(timeout: 5))
        attachScreenshot(named: "train-05-muscles-week")
        app.buttons["Freshness"].tap()
        XCTAssertTrue(app.staticTexts["How ready each muscle looks"].waitForExistence(timeout: 5))
        attachScreenshot(named: "train-06-muscles-freshness")
    }

    @MainActor
    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
