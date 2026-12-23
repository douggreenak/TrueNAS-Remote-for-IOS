import XCTest

/// Visits each top-level screen in demo mode and attaches a screenshot of each.
final class ScreenTourTests: XCTestCase {
    private let screens = ["Dashboard", "Storage", "Datasets", "Shares", "Data Protection", "Network",
                           "Credentials", "Apps", "Virtual Machines", "Containers", "Services",
                           "Reporting", "System", "App Settings"]

    @MainActor
    func testScreenTour() {
        tour()
    }

    @MainActor
    func testScreenTourInDarkMode() {
        tour(arguments: ["-demoAppearance", "dark"], suffix: "-dark")
    }

    @MainActor
    func testScreenTourWithLargeText() {
        tour(arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"],
             suffix: "-large")
    }

    @MainActor
    private func tour(arguments: [String] = [], suffix: String = "") {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES"] + arguments
        app.launch()
        for screen in screens {
            open(screen, in: app)
            sleep(2)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = screen + suffix
            shot.lifetime = .keepAlways
            add(shot)
        }
    }

    @MainActor
    func testRunningJobShowsProgress() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES"]
        app.launch()
        open("Data Protection", in: app)
        let cloudSync = app.buttons["Cloud Sync"].firstMatch
        XCTAssertTrue(cloudSync.waitForExistence(timeout: 30), app.debugDescription)
        cloudSync.tap()
        // Hidden tabs keep their own Play buttons, and a slow machine may still be
        // sliding this one in, so wait for whichever one can be tapped.
        let plays = app.buttons.matching(identifier: "Play")
        let deadline = Date().addingTimeInterval(30)
        var run: XCUIElement?
        repeat {
            run = plays.allElementsBoundByIndex.first { $0.isHittable }
        } while run == nil && Date() < deadline
        XCTAssertNotNil(run, app.debugDescription)
        run?.tap()
        XCTAssertTrue(app.buttons["Abort"].firstMatch.waitForExistence(timeout: 30))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Job"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testOfflineBanner() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES", "-demoScenario", "offline"]
        app.launch()
        XCTAssertTrue(app.buttons["Retry"].firstMatch.waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Offline"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testUnverifiedCertificateAsks() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES", "-demoScenario", "untrusted"]
        app.launch()
        XCTAssertTrue(app.alerts["Unverified Certificate"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Certificate"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testFailedLoadsAreShown() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES", "-demoScenario", "error"]
        app.launch()
        open("Shares", in: app)
        XCTAssertTrue(app.staticTexts["Could not load SMB shares"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["No SMB Shares"].exists)
        XCTAssertTrue(app.buttons["Try Again"].firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Failures"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testSignInAsksForACode() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES"]
        app.launch()
        open("App Settings", in: app)
        app.buttons["Add Server"].firstMatch.tap()
        let url = app.textFields["https://192.168.1.100"]
        XCTAssertTrue(url.waitForExistence(timeout: 30), app.debugDescription)
        url.tap()
        url.typeText("https://demo-nas")
        app.buttons["Password"].firstMatch.tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 10), app.debugDescription)
        username.tap()
        username.typeText("otp")
        app.secureTextFields["Password"].tap()
        app.secureTextFields["Password"].typeText("secret")
        app.buttons["Test Connection"].firstMatch.tap()

        let prompt = app.alerts["Two-Factor Code"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 30), app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Code"
        shot.lifetime = .keepAlways
        add(shot)
        prompt.textFields.firstMatch.typeText("123456")
        prompt.buttons["Sign In"].tap()
        XCTAssertTrue(app.staticTexts["Connected"].waitForExistence(timeout: 30), app.debugDescription)
        let done = XCTAttachment(screenshot: app.screenshot())
        done.name = "SignedIn"
        done.lifetime = .keepAlways
        add(done)
    }

    @MainActor
    func testEmptyListSaysSo() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES", "-demoScenario", "empty"]
        app.launch()
        open("Shares", in: app)
        XCTAssertTrue(app.staticTexts["No SMB Shares"].waitForExistence(timeout: 30), app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Empty"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testSearchNarrowsAList() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES"]
        app.launch()
        open("Shares", in: app)
        let search = app.textFields["Search SMB shares"]
        XCTAssertTrue(search.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(app.staticTexts["media"].exists)
        search.tap()
        search.typeText("priv")
        XCTAssertTrue(app.staticTexts["media"].waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["private"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Search"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testDisablingAShareAsksFirst() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES"]
        app.launch()
        open("Shares", in: app)
        let toggle = app.switches.firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
        toggle.tap()
        XCTAssertTrue(app.buttons["Disable Share"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Confirm"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testReadOnlyAccountCannotToggleShares() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES", "-demoScenario", "readonly"]
        app.launch()
        open("Shares", in: app)
        let toggle = app.switches.firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertFalse(toggle.isEnabled)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "ReadOnly"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testRejectedValueIsShownByItsField() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES"]
        app.launch()
        open("Datasets", in: app)
        let dataset = app.staticTexts["media"].firstMatch
        XCTAssertTrue(dataset.waitForExistence(timeout: 30), app.debugDescription)
        dataset.tap()
        let create = app.buttons["Create Snapshot"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 30), app.debugDescription)
        create.tap()
        let name = app.textFields["snapshotName"]
        XCTAssertTrue(name.waitForExistence(timeout: 30), app.debugDescription)
        name.tap()
        name.typeText("@")
        app.buttons["Create"].tap()
        XCTAssertTrue(app.staticTexts["error.name"].waitForExistence(timeout: 30), app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Form"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testJobsAndAlertsOpenFromAnyScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES"]
        app.launch()
        open("Network", in: app)
        let button = app.buttons["activity"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30), app.debugDescription)
        button.tap()
        let job = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Offsite photos'")).firstMatch
        XCTAssertTrue(job.waitForExistence(timeout: 30), app.debugDescription)
        attach("Jobs", app)
        job.tap()
        XCTAssertTrue(app.staticTexts["Access denied by the provider"].waitForExistence(timeout: 10))
        app.navigationBars["Job"].buttons.firstMatch.tap()
        app.segmentedControls.buttons["Alerts"].tap()
        let dismiss = app.buttons["Dismiss"].firstMatch
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10), app.debugDescription)
        dismiss.tap()
        let restore = app.buttons["Restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 10), app.debugDescription)
        attach("Alerts", app)
        restore.tap()
        XCTAssertTrue(restore.waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testSearchOpensTheMatchingTab() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Browse"].waitForExistence(timeout: 30))
        for (query, result, screen, tab) in [("samba", "SMB Shares", "Shares", "SMB"),
                                             ("nfs", "NFS Exports", "Shares", "NFS"),
                                             ("audit", "Audit Log", "System", "Audit")] {
            app.tabBars.buttons["Browse"].tap()
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
            field.tap()
            if app.buttons["Clear text"].exists { app.buttons["Clear text"].tap() }
            field.typeText(query)
            let row = app.buttons["result.\(result)"]
            XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
            attach("Search", app)
            row.tap()
            XCTAssertTrue(app.navigationBars[screen].waitForExistence(timeout: 10), app.debugDescription)
            let selected = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND selected == YES", tab)).firstMatch
            XCTAssertTrue(selected.waitForExistence(timeout: 10), app.debugDescription)
        }
    }

    @MainActor
    func testDashboardCardsLinkAndHide() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["health"].firstMatch.waitForExistence(timeout: 30), app.debugDescription)
        attach("Health", app)
        let network = app.buttons["card.network"]
        for _ in 0..<4 where !(network.exists && network.isHittable) { app.swipeUp() }
        network.tap()
        XCTAssertTrue(app.navigationBars["Network"].waitForExistence(timeout: 10), app.debugDescription)

        app.tabBars.buttons["Dashboard"].tap()
        let edit = app.buttons["Edit Cards"]
        for _ in 0..<5 where !(edit.exists && edit.isHittable) { app.swipeUp() }
        edit.tap()
        let toggle = app.switches["Network"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), app.debugDescription)
        attach("Cards", app)
        toggle.switches.firstMatch.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(network.waitForNonExistence(timeout: 10))
        // Settings outlast the test, so put it back.
        edit.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.switches.firstMatch.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(network.waitForExistence(timeout: 10))
    }

    @MainActor
    private func attach(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// At most two taps: a tab, or Browse and a row in it.
    @MainActor
    private func open(_ screen: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons[screen]
        XCTAssertTrue(app.tabBars.buttons["Dashboard"].waitForExistence(timeout: 30), app.debugDescription)
        if tab.exists { tab.tap(); return }
        app.tabBars.buttons["Browse"].tap()
        // Browse returns to its list when tapped while a section is open.
        if !app.navigationBars["Browse"].waitForExistence(timeout: 2) { app.tabBars.buttons["Browse"].tap() }
        let row = app.buttons[screen].firstMatch
        if !row.waitForExistence(timeout: 10) || !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.exists, "No way to reach \(screen)")
        row.tap()
        XCTAssertTrue(app.navigationBars[screen].waitForExistence(timeout: 10), app.debugDescription)
    }
}
