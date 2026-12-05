import XCTest

final class WorkspaceSmokeTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testWorkspaceAndSettings() {
        let app = launchWorkspace(appearance: "Light")
        capture("Today-light", from: app)
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Appearance"].exists)
        capture("Settings-light", from: app)
        app.tabBars.buttons["Hub"].tap()
        app.staticTexts["Work"].tap()
        XCTAssertTrue(app.staticTexts["Pack the spare controller"].waitForExistence(timeout: 10))
        capture("Tasks-light", from: app)
    }

    @MainActor
    func testEmailVerificationScreenDoesNotCrash() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing-verification", "-appearance", "Dark"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Verify your email"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["I’ve Verified My Email"].exists)
        XCTAssertTrue(app.buttons["Send Verification Link"].exists)
        app.buttons["I’ve Verified My Email"].tap()
        XCTAssertTrue(app.staticTexts["Verification is still pending. Open the latest email link and check again."].waitForExistence(timeout: 5))
        capture("Email-verification-dark", from: app)
    }

    @MainActor
    func testEngineeringOperationsScreens() {
        let app = launchWorkspace(appearance: "Dark")
        app.tabBars.buttons["Hub"].tap()
        let sprint = app.staticTexts["Engineering Sprint"]
        XCTAssertTrue(sprint.waitForExistence(timeout: 8))
        sprint.tap()
        XCTAssertTrue(app.navigationBars["Engineering Sprint"].waitForExistence(timeout: 8))
        capture("Engineering-sprint-dark", from: app)
    }

    @MainActor
    func testLoginLayout() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing-login", "-appearance", "Light"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Team Hub"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Continue with Email"].exists)
        capture("Sign-in-light", from: app)
        app.buttons["Continue with Email"].tap()
        XCTAssertTrue(app.textFields["Email address"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.secureTextFields["Password"].exists)
        capture("Email-sign-in-light", from: app)
    }

    @MainActor
    func testSignInAtAccessibilityTextSize() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing-login", "-appearance", "Dark",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Team Hub"].waitForExistence(timeout: 10))
        let email = app.buttons["Continue with Email"]
        if !email.isHittable { app.swipeUp() }
        XCTAssertTrue(email.isHittable)
        capture("Sign-in-accessibility-dark", from: app)
    }

    @MainActor
    func testOpenBriefAndUndoWatchlistRemoval() {
        let app = launchWorkspace(appearance: "Dark")
        let nextMatch = app.buttons["Open Match"]
        XCTAssertTrue(nextMatch.waitForExistence(timeout: 8))
        capture("Home-dark", from: app)
        nextMatch.tap()
        XCTAssertTrue(app.navigationBars["Match Day Brief"].waitForExistence(timeout: 8))
        capture("Match-day-brief-dark", from: app)
        app.tabBars.buttons["Teams"].tap()
        let save = app.buttons["Save team 36611"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        save.tap()
        let remove = app.buttons["Remove saved team 36611"]
        XCTAssertTrue(remove.waitForExistence(timeout: 8))
        remove.tap()
        app.buttons["Undo"].tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 8))
        capture("Teams-watchlist-dark", from: app)
    }

    @MainActor
    func testPracticeLabCountsCompletedTrials() {
        let app = launchWorkspace(appearance: "Dark")
        app.tabBars.buttons["Hub"].tap()
        let practice = app.staticTexts["Practice Lab"]
        for _ in 0..<6 {
            if practice.exists && practice.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(practice.waitForExistence(timeout: 8))
        XCTAssertTrue(practice.isHittable)
        practice.tap()
        app.buttons["New Practice Session"].tap()
        let title = "Autonomous repeatability"
        let objective = app.textFields["Test objective"]
        XCTAssertTrue(objective.waitForExistence(timeout: 8))
        objective.tap()
        objective.typeText(title)
        let revision = app.textFields["Robot revision"]
        revision.tap()
        revision.typeText("Rev B")
        app.navigationBars.buttons["Save"].tap()
        let session = app.staticTexts[title]
        XCTAssertTrue(session.waitForExistence(timeout: 8))
        session.tap()
        for title in ["Record Success", "Record Miss", "Record Incomplete"] {
            let attempt = app.buttons[title]
            for _ in 0..<3 where !attempt.isHittable { app.swipeUp() }
            XCTAssertTrue(attempt.isHittable)
            attempt.tap()
        }
        let summary = app.staticTexts["Successful trials, 1 of 2"]
        for _ in 0..<3 where !summary.isHittable { app.swipeDown() }
        XCTAssertTrue(summary.waitForExistence(timeout: 8))
        capture("Practice-results-dark", from: app)
    }

    @MainActor
    func testCompetitionAndConversationLayouts() {
        let layouts = [
            ("chat", "Team Chat", "Dark"),
            ("profile", "Team 36611", "Light"),
            ("scouting", "Match Draft", "Light")
        ]
        for (screen, title, appearance) in layouts {
            let app = XCUIApplication()
            app.launchArguments = ["--ui-testing-workspace", "--screen=" + screen, "-appearance", appearance]
            app.launch()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 15))
            capture(screen + "-" + appearance.lowercased(), from: app)
            app.terminate()
        }
    }

    @MainActor
    func testReportAndResolveRobotIssue() {
        let app = launchWorkspace(appearance: "Dark")
        let quickIssue = app.buttons["Report a Robot Issue"]
        for _ in 0..<3 where !quickIssue.isHittable { app.swipeUp() }
        quickIssue.tap()
        XCTAssertTrue(app.navigationBars["New Robot Issue"].waitForExistence(timeout: 8))
        let title = "Check connector " + String(UUID().uuidString.prefix(4))
        let titleField = app.textFields["Title"]
        XCTAssertTrue(titleField.exists)
        titleField.tap()
        titleField.typeText(title)
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 8))

        app.tabBars.buttons["Hub"].tap()
        app.staticTexts["Pit"].tap()
        app.staticTexts["Robot Issues"].tap()
        let saved = app.staticTexts[title]
        XCTAssertTrue(saved.waitForExistence(timeout: 8))
        saved.tap()
        XCTAssertTrue(app.navigationBars["Robot Issue"].waitForExistence(timeout: 8))
        capture("Robot-issue-dark", from: app)

        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Status")).firstMatch
        XCTAssertTrue(picker.exists)
        picker.tap()
        app.buttons["Resolved"].tap()
        let note = app.textFields["What fixed it?"].exists ? app.textFields["What fixed it?"] : app.textViews["What fixed it?"]
        note.tap()
        note.typeText("Reseated the connector.")
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Robot Issues"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts[title].exists)
    }

    @MainActor
    func testCompleteReadinessRun() {
        let app = launchWorkspace(appearance: "Dark")
        app.tabBars.buttons["Hub"].tap()
        app.staticTexts["Pit"].tap()
        app.staticTexts["Readiness Checklists"].tap()
        XCTAssertTrue(app.navigationBars["Readiness"].waitForExistence(timeout: 8))
        app.buttons["Pre-match"].tap()

        let items = ["Secure a charged battery", "Check connectors and fasteners", "Confirm starting configuration",
                     "Select the planned autonomous routine", "Verify controllers and Driver Station"]
        for item in items {
            let button = app.buttons[item]
            XCTAssertTrue(button.waitForExistence(timeout: 8))
            if button.value as? String != "Checked" { button.tap() }
        }
        let complete = app.buttons["Complete Run"]
        if !complete.isHittable { app.swipeUp() }
        XCTAssertTrue(complete.isEnabled)
        complete.tap()
        XCTAssertTrue(app.staticTexts["Completed by"].waitForExistence(timeout: 8))
        capture("Readiness-dark", from: app)
    }

    @MainActor
    private func launchWorkspace(appearance: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing-workspace", "-appearance", appearance]
        app.launch()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func capture(_ name: String, from app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
