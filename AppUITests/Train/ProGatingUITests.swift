import XCTest

/// Free tier against the in-memory store: the weekly muscle map, muscle freshness and the
/// next-session suggestion are locked, logging and the workout heatmap are not, and buying
/// OpenStrain Pro unlocks them.
final class ProGatingUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testMusclesAndSuggestionsAreLockedUntilProIsBought() {
        let app = XCUIApplication()
        app.launchArguments = ["-openstrain-in-memory", "-openstrain-fake-store"]
        app.launch()

        // Free: logging a workout and its heatmap work; the suggestion for next time is locked.
        TrainFlow.logWorkoutAndOpenSummary(app: app)
        XCTAssertTrue(app.staticTexts["Chest"].waitForExistence(timeout: 5))
        let lockedSuggestion = app.buttons["pro.locked.progressionSuggestions"]
        var swipes = 0
        while !lockedSuggestion.exists, swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(lockedSuggestion.exists, "the next-session suggestion should be locked in the free tier")
        let suggestionText = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'Add weight' OR label BEGINSWITH 'Repeat ' OR label BEGINSWITH 'Take weight off'")
        ).firstMatch
        XCTAssertFalse(suggestionText.exists, "a suggestion is readable although it is locked")
        attach("pro-01-summary-locked")
        TrainFlow.closeSummary(app: app)

        // Free: both Muscles views show a locked card instead of the map.
        app.buttons["train.muscles"].tap()
        let lockedWeek = app.buttons["pro.locked.weeklyMuscleMap"]
        XCTAssertTrue(lockedWeek.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Effective sets, last 7 days"].exists)
        attach("pro-02-muscles-locked")
        app.buttons["Freshness"].tap()
        let lockedFreshness = app.buttons["pro.locked.muscleFreshness"]
        XCTAssertTrue(lockedFreshness.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["How ready each muscle looks"].exists)

        // Buying Pro in the paywall unlocks both.
        lockedFreshness.tap()
        let buy = app.buttons["paywall.buy"]
        XCTAssertTrue(buy.waitForExistence(timeout: 5))
        buy.tap()
        XCTAssertTrue(app.staticTexts["Pro is unlocked. Thank you."].waitForExistence(timeout: 10))
        app.buttons["Close"].tap()
        XCTAssertTrue(app.staticTexts["How ready each muscle looks"].waitForExistence(timeout: 5))
        XCTAssertFalse(lockedFreshness.exists)
        app.buttons["This week"].tap()
        XCTAssertTrue(app.staticTexts["Effective sets, last 7 days"].waitForExistence(timeout: 5))
        attach("pro-03-muscles-unlocked")
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
