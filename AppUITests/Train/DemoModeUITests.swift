import XCTest

/// Demo mode ("Try with sample data"): the sample strength workouts have logged sets, so the
/// freshness card is on Today and the Train tab has workouts, records and a weekly muscle map.
final class DemoModeUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testSampleDataShowsStrengthTrainingEverywhere() {
        let app = XCUIApplication()
        app.launchArguments = ["-openstrain-in-memory", "-openstrain-sample-data"]
        app.launch()
        XCTAssertTrue(app.buttons["today.recovery"].waitForExistence(timeout: 60))

        let card = app.buttons["today.freshness"]
        var swipes = 0
        while !(card.exists && card.isHittable), swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(card.exists && card.isHittable, "the muscle freshness card is not on Today")
        attach("demo-01-today-freshness-card")
        card.tap()
        XCTAssertTrue(app.staticTexts["How ready each muscle looks"].waitForExistence(timeout: 10))
        attach("demo-02-freshness-from-today")

        app.tabBars.firstMatch.buttons["Train"].tap()
        XCTAssertTrue(app.buttons["train.startEmpty"].waitForExistence(timeout: 10))
        let recent = app.staticTexts["Recent workouts"]
        swipes = 0
        while !recent.exists, swipes < 4 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(recent.exists, "the sample strength workouts are not listed")
        attach("demo-03-train")

        // The newest sample workout is scored (it shows Strain) and has its sets and heatmap.
        let scored = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Strain '")).firstMatch
        XCTAssertTrue(scored.waitForExistence(timeout: 5), "no sample workout shows a Strain")
        scored.tap()
        XCTAssertTrue(app.staticTexts["Muscles worked"].waitForExistence(timeout: 10))
        attach("demo-04-sample-workout")
        // The list is lazy: the exercises sit below the heatmap and the muscle list.
        let exercise = app.buttons["Exercise details"].firstMatch
        swipes = 0
        while !exercise.exists, swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(exercise.exists, "the sample workout has no sets")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' kg × '")).firstMatch.exists)
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
