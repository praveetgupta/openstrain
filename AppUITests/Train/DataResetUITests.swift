import XCTest

/// "Delete all data" in Settings must empty the Train tab and the Journal while they are alive.
final class DataResetUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testDeleteAllDataEmptiesTrainAndJournal() {
        let app = XCUIApplication()
        app.launchArguments.append("-openstrain-in-memory")
        app.launch()
        let tabs = app.tabBars.firstMatch

        TrainFlow.logWorkoutAndOpenSummary(app: app)
        TrainFlow.closeSummary(app: app)

        tabs.buttons["Journal"].tap()
        let ready = app.buttons["How ready do you feel? 4 of 5"]
        XCTAssertTrue(ready.waitForExistence(timeout: 10))
        ready.tap()
        XCTAssertTrue(ready.isSelected)

        tabs.buttons["Settings"].tap()
        // Settings is a lazy list: the button exists only while its row is loaded, so scroll to it.
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        let delete = app.buttons["settings.deleteAll"]
        var swipes = 0
        while !(delete.exists && delete.isHittable), swipes < 10 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(delete.exists && delete.isHittable, "Delete all data was not found in Settings")
        delete.tap()
        let confirm = app.buttons.matching(identifier: "settings.deleteAllConfirm").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["settings.deleteAllDone"].waitForExistence(timeout: 30), "delete all did not finish")

        tabs.buttons["Train"].tap()
        XCTAssertTrue(app.buttons["train.startEmpty"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Recent workouts"].exists, "the deleted workout is still listed")
        XCTAssertFalse(app.staticTexts["Records"].exists)

        tabs.buttons["Journal"].tap()
        XCTAssertTrue(ready.waitForExistence(timeout: 10))
        XCTAssertFalse(ready.isSelected, "the deleted check-in answer is still shown")
        XCTAssertTrue(app.switches["Alcohol"].waitForExistence(timeout: 5), "the default questions come back")
    }
}
