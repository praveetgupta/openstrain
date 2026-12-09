import XCTest

final class TrainFlowUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testTheSharedTrainFlowWorksOnItsOwn() {
        let app = XCUIApplication()
        app.launchArguments.append("-openstrain-in-memory")
        app.launch()
        TrainFlow.logWorkoutAndOpenSummary(app: app)
        XCTAssertTrue(app.staticTexts["Chest"].waitForExistence(timeout: 5))
        TrainFlow.closeSummary(app: app)
        XCTAssertTrue(app.staticTexts["Records"].exists)

        app.buttons["train.history"].tap()
        XCTAssertTrue(app.staticTexts["history.month"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Workouts this month"].exists)
        attach("train-08-history-calendar")
        app.navigationBars.buttons.firstMatch.tap()

        let record = app.staticTexts["Heaviest weight: 80 kg"].firstMatch
        if !record.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        record.tap()
        XCTAssertTrue(app.staticTexts["Muscles"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Main"].exists)
        attach("train-09-exercise-detail")
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
