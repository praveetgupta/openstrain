import XCTest

/// Apple's accessibility audit on lane A's main screens, at the default text size and at a
/// large accessibility size.
final class AccessibilityUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    @MainActor
    private func launch(largeText: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-openstrain-in-memory", "-openstrain-sample-data"]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        }
        app.launch()
        XCTAssertTrue(app.buttons["today.recovery"].waitForExistence(timeout: 60))
        return app
    }

    /// Runs Apple's audit on the current screen and fails once per finding.
    ///
    /// Left out, with the reason:
    /// - Contrast and clipping of rows under the translucent tab bar or under the bar at the top of
    ///   the screen: after a scroll a row can rest there, and it is then measured through the bar's blur.
    /// - Contrast of the system's own list section headers ("Your data"): the system style in dark mode.
    /// - Text-size findings on an element with no label and no identifier. For these checks the
    ///   audit enlarges the text itself and can report a node that no longer exists afterwards
    ///   (seen in lane B's audit too): nothing a person reads.
    /// - At the default text size, the two text-size checks. There the audit predicts how text would
    ///   behave when enlarged and flags standard list rows that do scale. The large-text test renders
    ///   the same screens at an accessibility size and runs every check on what is really drawn.
    @MainActor
    private func audit(_ app: XCUIApplication, _ screen: String, measuresTextSize: Bool) {
        var found: [String] = []
        do {
            let tabBar = app.tabBars.firstMatch.frame
            // The status bar and, when there is one, the navigation bar below it.
            let navigationBar = app.navigationBars.firstMatch
            let topBarBottom = navigationBar.exists ? navigationBar.frame.maxY : 60
            try app.performAccessibilityAudit { issue in
                let element = issue.element
                let underABar = element.map { $0.frame.intersects(tabBar) || $0.frame.minY < topBarBottom } ?? false
                if underABar, issue.auditType == .contrast || issue.auditType == .textClipped { return true }
                if issue.auditType == .contrast, Self.systemSectionHeaders.contains(element?.label ?? "") { return true }
                let isTextSizeFinding = issue.auditType == .dynamicType || issue.auditType == .textClipped
                if !measuresTextSize, isTextSizeFinding { return true }
                let name = [element?.identifier, element?.label].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " / ")
                if name.isEmpty, isTextSizeFinding { return true }
                found.append("\(issue.compactDescription): \(name.isEmpty ? "unnamed element" : name)")
                return true
            }
        } catch {
            XCTFail("audit of \(screen) could not run: \(error)")
        }
        for line in Set(found).sorted() {
            XCTFail("AUDIT \(screen) | \(line)")
        }
    }

    private static let systemSectionHeaders: Set<String> = ["Apple Health", "Data sources", "Stored data", "Your data", "OpenStrain Pro", "About"]

    @MainActor
    func testAuditAtTheDefaultTextSize() {
        let app = launch(largeText: false)
        audit(app, "Today", measuresTextSize: false)
        app.buttons["today.recovery"].tap()
        XCTAssertTrue(app.buttons["recovery.method"].waitForExistence(timeout: 20))
        audit(app, "Recovery", measuresTextSize: false)
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.firstMatch.buttons["Trends"].tap()
        app.buttons["trends.healthMonitor"].tap()
        XCTAssertTrue(app.staticTexts["Heart rate variability"].waitForExistence(timeout: 20))
        audit(app, "Health Monitor", measuresTextSize: false)
        app.tabBars.firstMatch.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["settings.profile"].waitForExistence(timeout: 10))
        audit(app, "Settings", measuresTextSize: false)
    }

    @MainActor
    func testAuditAndLayoutAtALargeTextSize() {
        let app = launch(largeText: true)
        attach("60-today-large-text")
        audit(app, "Today (large text)", measuresTextSize: true)
        app.buttons["today.recovery"].tap()
        XCTAssertTrue(app.buttons["recovery.method"].waitForExistence(timeout: 20))
        attach("61-recovery-large-text")
        audit(app, "Recovery (large text)", measuresTextSize: true)
        app.navigationBars.buttons.firstMatch.tap()
        app.swipeUp()
        attach("62-today-chips-large-text")
        app.tabBars.firstMatch.buttons["Trends"].tap()
        app.buttons["trends.healthMonitor"].tap()
        XCTAssertTrue(app.staticTexts["Heart rate variability"].waitForExistence(timeout: 20))
        attach("63-health-monitor-large-text")
        audit(app, "Health Monitor (large text)", measuresTextSize: true)
        app.tabBars.firstMatch.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["settings.profile"].waitForExistence(timeout: 10))
        attach("64-settings-large-text")
        app.swipeUp()
        // Let the scroll come to rest: the audit measures what is on screen at that instant.
        _ = app.staticTexts["no such text"].waitForExistence(timeout: 1.5)
        attach("65-settings-large-text-2")
        audit(app, "Settings (large text)", measuresTextSize: true)
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
