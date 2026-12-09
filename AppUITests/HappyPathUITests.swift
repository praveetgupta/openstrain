import XCTest

/// The whole first session: onboarding with sample data, the scores, a logged workout with its
/// muscles, and the workout back on Today.
final class HappyPathUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testFirstSessionFromOnboardingToALoggedWorkout() {
        let app = XCUIApplication()
        app.launchArguments = ["-openstrain-in-memory", "-openstrain-onboarding"]
        app.launch()

        // Onboarding: the demo button on the first screen.
        let sample = app.buttons["onboarding.sampleData"]
        XCTAssertTrue(sample.waitForExistence(timeout: 15))
        sample.tap()

        // Today with scores from the sample history.
        XCTAssertTrue(app.buttons["today.recovery"].waitForExistence(timeout: 60), "Today did not appear after onboarding")
        XCTAssertTrue(app.buttons["today.strain"].exists)
        XCTAssertTrue(app.buttons["today.sleep"].exists)
        XCTAssertTrue(app.staticTexts["today.coach"].exists)

        // Log a workout (lane B's steps): summary with the muscles worked.
        TrainFlow.logWorkoutAndOpenSummary(app: app)
        attach("50-happy-path-summary")
        TrainFlow.closeSummary(app: app)

        // Back on Today the new workout is listed with its strain.
        app.tabBars.firstMatch.buttons["Today"].tap()
        XCTAssertTrue(app.staticTexts["Workouts"].waitForExistence(timeout: 15))
        let logged = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Strain '"))
        XCTAssertGreaterThan(logged.count, 0, "the logged workout has no strain on Today")
        attach("51-happy-path-today")
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
