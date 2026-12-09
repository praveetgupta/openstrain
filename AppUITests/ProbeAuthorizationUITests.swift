import XCTest

/// Runs the HealthKit probe against the Simulator's real Health store, including the system
/// permission sheet. The sheet is Apple's UI and its labels can change between iOS versions, so
/// this test only runs on request: `OPENSTRAIN_PROBE_UITEST=1 scripts/ci.sh` sets the
/// `TEST_RUNNER_` variable that enables it.
final class ProbeAuthorizationUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testProbeRequestsAuthorizationAndFinishes() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["OPENSTRAIN_PROBE_UITEST"] == "1",
            "Set OPENSTRAIN_PROBE_UITEST=1 to run the HealthKit permission-sheet test"
        )
        let app = XCUIApplication()
        app.launch()
        app.tabBars.firstMatch.buttons["Settings"].tap()
        app.buttons["HealthKit probe"].tap()
        app.buttons["probe.run"].tap()

        // First run only: the Health permission sheet.
        let selectAll = app.cells["UIA.Health.AuthSheet.AllCategoryButton"]
        if selectAll.waitForExistence(timeout: 15) {
            let sheet = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            sheet.name = "04-health-permission-sheet"
            sheet.lifetime = .keepAlways
            add(sheet)
            selectAll.tap()
            // The confirm button is at the bottom of a lazily loaded list: scroll until it exists.
            let confirm = app.descendants(matching: .any)["UIA.Health.Allow.Button"]
            var swipes = 0
            while !confirm.exists, swipes < 8 {
                app.swipeUp()
                swipes += 1
            }
            XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no confirm button on the Health permission sheet")
            confirm.tap()

            // iOS 27 adds a second page: how much history to share (past 30 days, or everything).
            let allHistory = app.staticTexts["All Recorded Data and Future Data"]
            if allHistory.waitForExistence(timeout: 5) {
                let historyPage = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                historyPage.name = "05-health-history-choice"
                historyPage.lifetime = .keepAlways
                add(historyPage)
                allHistory.tap()
                app.buttons["Allow"].firstMatch.tap()
            }
        }

        let finished = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Finished:'")).firstMatch
        XCTAssertTrue(finished.waitForExistence(timeout: 30), "the probe did not finish")
        let result = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        result.name = "06-probe-finished"
        result.lifetime = .keepAlways
        add(result)
    }
}
