import XCTest

/// Apple's accessibility audit on lane B's screens (Train, Journal, weekly report), at the
/// default text size and at a large accessibility size. Same rules as `AccessibilityUITests`.
final class TrainAccessibilityUITests: XCTestCase {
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
    /// - At the default text size, the two text-size checks. For them the audit enlarges the text
    ///   itself; the large-text test draws the screens at an accessibility size instead and
    ///   checks what is really on screen.
    /// - Findings without an element. While the audit enlarges the text it reports contrast and
    ///   size findings for nodes that no longer exist afterwards, so they cannot be located.
    ///   They disappear when the text-size checks are not run.
    /// - Contrast and clipping under the translucent tab bar, navigation bar or "Add exercise"
    ///   bar: they are measured through the blur.
    /// - The system's own navigation-bar buttons (Cancel, Finish, Done): their glass style and
    ///   capped text size are the system's.
    /// - Contrast and clipping of the system's list section headers: the system style in dark
    ///   mode, and a header is cut off whenever the list has scrolled it half out of view.
    /// - Contrast at the large size: it does not finish in time on the longer screens there
    ///   (the active workout, the summary). The same colours are checked at the default size.
    @MainActor
    private func audit(
        _ app: XCUIApplication, _ screen: String, measuresTextSize: Bool, skipping skipped: XCUIAccessibilityAuditType = []
    ) {
        var found: [String] = []
        // One check per pass: a single audit of everything runs out of time on the active workout,
        // whose clock redraws every second.
        // Contrast is checked at the default size only. It does not depend on the text size, and
        // at the large size that one check sometimes runs out of time on the longer screens.
        var passes: [XCUIAccessibilityAuditType] = [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
        passes += measuresTextSize ? [.dynamicType, .textClipped] : [.contrast]
        for types in passes where !skipped.contains(types) {
            audit(app, screen, types: types, into: &found)
        }
        for line in Set(found).sorted() {
            XCTFail("AUDIT \(screen) | \(line)")
        }
    }

    @MainActor
    private func audit(_ app: XCUIApplication, _ screen: String, types: XCUIAccessibilityAuditType, into found: inout [String]) {
        var issues: [String] = []
        do {
            let tabBar = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame : .zero
            // Everything from the top of the screen to the bottom edge of the navigation bar.
            let navigationBar = app.navigationBars.firstMatch.exists
                ? CGRect(x: 0, y: -200, width: 2000, height: app.navigationBars.firstMatch.frame.maxY + 200) : .zero
            let addExercise = app.buttons["workout.addExercise"]
            let bottomBar = addExercise.exists ? addExercise.frame.insetBy(dx: -40, dy: -24) : .zero
            try app.performAccessibilityAudit(for: types) { issue in
                guard let element = issue.element else { return true }
                let frame = element.frame
                let underBar = frame.intersects(tabBar) || frame.intersects(navigationBar) || frame.intersects(bottomBar)
                let visual = issue.auditType == .contrast || issue.auditType == .textClipped || issue.auditType == .dynamicType
                if underBar, visual { return true }
                let headerCheck = issue.auditType == .contrast || issue.auditType == .textClipped
                if headerCheck, Self.sectionHeaders.contains(element.label) { return true }
                let name = [element.identifier, element.label].filter { !$0.isEmpty }.joined(separator: " / ")
                let place = "[\(element.elementType.rawValue) \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))]"
                issues.append("\(issue.compactDescription): \(name.isEmpty ? "unnamed element" : name) \(place)")
                return true
            }
        } catch {
            XCTFail("audit of \(screen) (checks \(types.rawValue)) could not run: \(error)")
        }
        found += issues
    }

    private static let sectionHeaders: Set<String> = [
        "Routines", "Recent workouts", "Records", "Muscles worked", "Session", "New records", "Next time", "Notes",
        "Effective sets, last 7 days", "Weekly target per muscle", "How ready each muscle looks", "Workouts this month",
        "Muscles", "History", "Estimated 1RM (kg)", "Morning check-in", "Yesterday", "What goes with your Recovery", "Strength training",
        "Records this week"
    ]

    /// Walks every lane B screen, auditing each one.
    @MainActor
    private func walk(_ app: XCUIApplication, largeText: Bool) {
        let suffix = largeText ? " (large text)" : ""
        func check(_ screen: String, shot: String, skipping skipped: XCUIAccessibilityAuditType = []) {
            if largeText { attach(shot) }
            audit(app, screen + suffix, measuresTextSize: largeText, skipping: skipped)
        }
        let tabs = app.tabBars.firstMatch

        tabs.buttons["Train"].tap()
        XCTAssertTrue(app.buttons["train.startEmpty"].waitForExistence(timeout: 10))
        check("Train", shot: "70-train-large-text")

        app.buttons["train.muscles"].tap()
        XCTAssertTrue(app.staticTexts["Effective sets, last 7 days"].waitForExistence(timeout: 10))
        check("Muscles week", shot: "71-muscles-week-large-text")
        app.buttons["Freshness"].tap()
        XCTAssertTrue(app.staticTexts["How ready each muscle looks"].waitForExistence(timeout: 5))
        check("Muscles freshness", shot: "72-muscles-freshness-large-text")
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons["train.history"].tap()
        XCTAssertTrue(app.staticTexts["history.month"].waitForExistence(timeout: 5))
        check("History calendar", shot: "73-history-large-text")
        app.navigationBars.buttons.firstMatch.tap()

        let scored = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Strain '")).firstMatch
        scrollTo(scored, in: app)
        scored.tap()
        XCTAssertTrue(app.staticTexts["Muscles worked"].waitForExistence(timeout: 10))
        check("Workout detail", shot: "74-workout-detail-large-text")
        let exercise = app.buttons["Exercise details"].firstMatch
        scrollTo(exercise, in: app)
        exercise.tap()
        XCTAssertTrue(app.staticTexts["Main"].waitForExistence(timeout: 10))
        check("Exercise detail", shot: "75-exercise-detail-large-text")
        app.swipeUp()
        check("Exercise detail, lower part", shot: "76-exercise-detail-2-large-text")
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()

        let start = app.buttons["train.startEmpty"]
        var pulls = 0
        while !(start.exists && start.isHittable), pulls < 8 {
            app.swipeDown()
            pulls += 1
        }
        start.tap()
        let quickLog = app.textFields["workout.quickLog"]
        // A tap while the list is still settling after the scroll can miss: try once more.
        if !quickLog.waitForExistence(timeout: 5) { start.tap() }
        XCTAssertTrue(quickLog.waitForExistence(timeout: 5))
        quickLog.tap()
        quickLog.typeText("bench 80x8x2, pull ups 8\n")
        XCTAssertTrue(app.staticTexts["Pullups"].waitForExistence(timeout: 5))
        check("Active workout", shot: "77-active-workout-large-text")
        app.buttons["workout.finish"].tap()
        XCTAssertTrue(app.navigationBars["Workout saved"].waitForExistence(timeout: 10))
        check("Workout summary", shot: "78-summary-large-text")
        app.swipeUp()
        check("Workout summary, lower part", shot: "79-summary-2-large-text")
        app.buttons["summary.done"].tap()

        tabs.buttons["Journal"].tap()
        XCTAssertTrue(app.staticTexts["Morning check-in"].waitForExistence(timeout: 10))
        check("Journal", shot: "80-journal-large-text")

        tabs.buttons["Trends"].tap()
        app.buttons["Weekly report"].tap()
        XCTAssertTrue(app.navigationBars["Weekly report"].waitForExistence(timeout: 10))
        check("Weekly report", shot: "81-weekly-report-large-text")
    }

    @MainActor
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        var swipes = 0
        while !(element.exists && element.isHittable), swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(element.exists, "could not scroll to \(element)")
    }

    @MainActor
    func testAuditAtTheDefaultTextSize() {
        walk(launch(largeText: false), largeText: false)
    }

    @MainActor
    func testAuditAndLayoutAtALargeTextSize() {
        walk(launch(largeText: true), largeText: true)
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
