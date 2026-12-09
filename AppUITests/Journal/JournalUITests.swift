import XCTest

/// Answers the morning check-in and a behaviour, and adds a custom one.
final class JournalUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testMorningCheckInAndBehaviours() {
        let app = XCUIApplication()
        app.launchArguments.append("-openstrain-in-memory")
        app.launch()

        app.tabBars.firstMatch.buttons["Journal"].tap()
        XCTAssertTrue(app.staticTexts["Morning check-in"].waitForExistence(timeout: 10))
        let ready = app.buttons["How ready do you feel? 4 of 5"]
        XCTAssertTrue(ready.waitForExistence(timeout: 5))
        ready.tap()
        XCTAssertTrue(ready.isSelected)
        app.buttons["How sore are you? 2 of 5"].tap()

        let alcohol = app.switches["Alcohol"]
        XCTAssertTrue(alcohol.waitForExistence(timeout: 5))
        alcohol.switches.firstMatch.tap()

        let field = app.textFields["journal.newBehaviour"]
        if !field.isHittable { app.swipeUp() }
        field.tap()
        field.typeText("Sauna\n")
        XCTAssertTrue(app.switches["Sauna"].waitForExistence(timeout: 5))
        let impactHeader = app.staticTexts["What goes with your Recovery"]
        if !impactHeader.exists { app.swipeUp() }
        XCTAssertTrue(impactHeader.waitForExistence(timeout: 5))

        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "journal-01"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
