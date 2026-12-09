import XCTest

/// Launches with sample data and checks that the seeded database is visible in Settings.
final class SampleDataUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testSampleDataIsLoadedAtLaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-openstrain-in-memory", "-openstrain-sample-data"]
        app.launch()

        // Give the seeding task a moment, then open Settings, which counts what is stored.
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        sleep(3)
        app.tabBars.firstMatch.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Sample data"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Nights of sleep"].exists)

        attach("10-settings-sample-data")

        // Export: the button is further down the list.
        let export = app.buttons["settings.export"]
        var swipes = 0
        while !export.isHittable, swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        export.tap()
        XCTAssertTrue(app.staticTexts["settings.exportSummary"].waitForExistence(timeout: 60), "the export did not finish")
        XCTAssertTrue(app.buttons["settings.exportShare"].exists || app.otherElements["settings.exportShare"].exists)
        attach("11-settings-export")

        // Delete all data: confirm, then Settings counts are zero and Today is empty again.
        let delete = app.buttons["settings.deleteAll"]
        if !delete.isHittable { app.swipeUp() }
        delete.tap()
        // The system dialog exposes its button more than once in the accessibility tree.
        let confirm = app.buttons.matching(identifier: "settings.deleteAllConfirm").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        attach("12-settings-delete-confirm")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["settings.deleteAllDone"].waitForExistence(timeout: 30), "delete all did not finish")
        XCTAssertFalse(app.staticTexts["settings.exportSummary"].exists)
        app.tabBars.firstMatch.buttons["Today"].tap()
        XCTAssertTrue(app.buttons["today.trySampleData"].waitForExistence(timeout: 15), "Today still shows data after delete all")
        attach("13-today-after-delete")
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
