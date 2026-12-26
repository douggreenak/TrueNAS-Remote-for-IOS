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

    /// Xcode's log of every element it looks at would go through the app's output. On GitHub's Macs that was
    /// millions of lines, and the app stopped answering while it waited to write them.
    @MainActor
    private func quietApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["OS_ACTIVITY_DT_MODE"] = "NO"
        return app
    }

    @MainActor
    private func tour(arguments: [String] = [], suffix: String = "") {
        let app = quietApp()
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
        let app = quietApp()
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
        let app = quietApp()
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
        let app = quietApp()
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
        let app = quietApp()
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

    /// Forms and charts say which part is missing, and the GPU form does not start from an empty list.
    @MainActor
    func testMissingPartsAreShown() {
        let app = launchDemo("-demoFailing", "system.advanced.config,pool.dataset.query,reporting.get_data,update.config")
        open("System", in: app)
        hittable("Update", in: app)?.tap()
        XCTAssertTrue(app.staticTexts["Could not load the update settings"].waitForExistence(timeout: 10), app.debugDescription)
        attach("Missing-Update", app)
        hittable("Settings", in: app)?.tap()
        let gpus = app.buttons["Isolated GPUs"]
        XCTAssertTrue(app.buttons["Web Interface"].waitForExistence(timeout: 10), app.debugDescription)
        for _ in 0..<5 where !canTap(gpus, in: app) { app.swipeUp() }
        gpus.tap()
        let form = app.navigationBars["Isolated GPUs"]
        XCTAssertTrue(app.staticTexts["Demo error for system.advanced.config"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(form.buttons["Save"].isEnabled)
        XCTAssertEqual(app.switches.count, 0)
        attach("Missing-GPUs", app)
        form.buttons["Cancel"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 10))

        open("Data Protection", in: app)
        let row = app.staticTexts["tank/media"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.tap()
        XCTAssertTrue(app.staticTexts["Could not load the datasets"].waitForExistence(timeout: 10), app.debugDescription)
        attach("Missing-Datasets", app)
        app.navigationBars["Edit Snapshot Task"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Edit Snapshot Task"].waitForNonExistence(timeout: 10))

        open("Dashboard", in: app)
        app.swipeUp(velocity: .slow)   // the warnings cover the lower cards
        hittable("CPU", in: app)?.tap()
        XCTAssertTrue(app.staticTexts["Could not load CPU history"].waitForExistence(timeout: 15), app.debugDescription)
        attach("Missing-CPU", app)
    }

    @MainActor
    func testSignInAsksForACode() {
        let app = quietApp()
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
        let app = quietApp()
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
        let app = quietApp()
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
        let app = quietApp()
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
        let app = quietApp()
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
        let app = quietApp()
        app.launchArguments = ["-demoMode", "YES"]
        app.launch()
        open("Datasets", in: app)
        let dataset = app.staticTexts["media"].firstMatch
        XCTAssertTrue(dataset.waitForExistence(timeout: 30), app.debugDescription)
        dataset.tap()
        let create = app.buttons["Create Snapshot"].firstMatch
        scroll(to: create, in: app)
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
        let app = quietApp()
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
        let app = quietApp()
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
        let app = quietApp()
        app.launchArguments = ["-demoMode", "YES"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["health"].firstMatch.waitForExistence(timeout: 30), app.debugDescription)
        attach("Health", app)
        let network = app.buttons["card.network"]
        for _ in 0..<4 where !canTap(network, in: app) { app.swipeUp() }
        network.tap()
        XCTAssertTrue(app.navigationBars["Network"].waitForExistence(timeout: 10), app.debugDescription)

        app.tabBars.buttons["Dashboard"].tap()
        let edit = app.buttons["Edit Cards"]
        for _ in 0..<5 where !canTap(edit, in: app) { app.swipeUp() }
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
    func testDatasetFormsAndSnapshots() {
        let app = quietApp()
        app.launchArguments = ["-demoMode", "YES"]
        app.launch()
        open("Datasets", in: app)
        let dataset = app.staticTexts["media"].firstMatch
        XCTAssertTrue(dataset.waitForExistence(timeout: 30), app.debugDescription)
        dataset.tap()
        XCTAssertTrue(app.navigationBars["media"].waitForExistence(timeout: 10), app.debugDescription)
        attach("Dataset", app)
        scroll(to: app.buttons["Add Dataset Inside"], in: app)
        app.buttons["Add Dataset Inside"].tap()
        XCTAssertTrue(app.textFields["datasetName"].waitForExistence(timeout: 10), app.debugDescription)
        attach("DatasetForm", app)
        app.buttons["Cancel"].tap()

        scroll(to: app.buttons["Delete"].firstMatch, in: app)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["SMB Share: media"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["Delete Dataset"].isEnabled)
        attach("DeleteDataset", app)
        app.buttons["Cancel"].tap()

        app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Snapshots'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["auto-2"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Select"].tap()
        app.staticTexts["auto-2"].tap()
        app.staticTexts["auto-3"].tap()
        attach("Snapshots", app)
        app.buttons["deleteSelected"].tap()
        let name = app.textFields["confirmName"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), app.debugDescription)
        attach("DeleteSnapshots", app)
        name.tap()
        name.typeText("tank/media")
        let delete = app.buttons["Delete 2 Snapshots"].firstMatch
        scroll(to: delete, in: app)
        delete.tap()
        // The demo server refuses to delete one of them.
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.alerts.staticTexts["auto-3: Snapshot has dependent clones"].exists, app.debugDescription)
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(app.staticTexts["auto-3"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["auto-2"].exists)
    }

    @MainActor
    func testLockAndUnlockADataset() {
        let app = launchDemo()
        open("Datasets", in: app)
        let dataset = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'private'")).firstMatch
        XCTAssertTrue(dataset.waitForExistence(timeout: 30), app.debugDescription)
        dataset.tap()
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Encryption'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Lock"].waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        attach("Encryption", app)
        app.buttons["Lock"].tap()
        XCTAssertTrue(app.navigationBars["Lock Dataset"].waitForExistence(timeout: 10), app.debugDescription)
        attach("LockDataset", app)
        // The page underneath has a button of the same name.
        hittable("Lock", in: app)?.tap()

        let unlock = app.buttons["Unlock"]
        XCTAssertTrue(unlock.waitForExistence(timeout: 20), app.debugDescription)
        unlock.tap()
        let field = app.secureTextFields["secret"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        field.tap()
        field.typeText("wrong")
        app.navigationBars["Unlock Dataset"].buttons["Unlock"].tap()
        XCTAssertTrue(app.staticTexts["That is not the right passphrase."].waitForExistence(timeout: 20), app.debugDescription)
        attach("UnlockDataset", app)
        app.navigationBars["Unlock Dataset"].buttons["Cancel"].tap()
    }

    @MainActor
    func testScrubControlsAndWipe() {
        let app = launchDemo()
        open("Storage", in: app)
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'tank'")).firstMatch.tap()
        scroll(to: app.buttons["Start Scrub"], in: app)
        app.buttons["Start Scrub"].tap()
        app.alerts.buttons["Scrub"].tap()
        let pause = app.buttons["Pause Scrub"]
        XCTAssertTrue(pause.waitForExistence(timeout: 15), app.debugDescription)
        attach("ScrubRunning", app)
        pause.tap()
        XCTAssertTrue(app.buttons["Resume Scrub"].waitForExistence(timeout: 15), app.debugDescription)
        attach("ScrubPaused", app)
        app.buttons["Stop Scrub"].tap()
        XCTAssertTrue(app.buttons["Start Scrub"].waitForExistence(timeout: 15), app.debugDescription)
        app.navigationBars.buttons.firstMatch.tap()

        hittable("Disks", in: app)?.tap()
        let disk = app.staticTexts["sdg"]
        scroll(to: disk, in: app)
        disk.tap()
        let wipe = app.buttons["Wipe"]
        scroll(to: wipe, in: app)
        attach("Disk", app)
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.navigationBars["Edit sdg"].waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        attach("DiskForm", app)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Edit sdg"].waitForNonExistence(timeout: 10))
        sleep(1)
        wipe.tap()
        XCTAssertTrue(app.textFields["confirmName"].waitForExistence(timeout: 10), app.debugDescription)
        let confirm = app.navigationBars["Wipe sdg"].buttons["Wipe"]
        XCTAssertFalse(confirm.isEnabled)
        attach("WipeDisk", app)
        app.textFields["confirmName"].tap()
        app.textFields["confirmName"].typeText("sdg")
        XCTAssertTrue(confirm.isEnabled)
    }

    @MainActor
    func testScrubScheduleForm() {
        let app = launchDemo()
        open("Data Protection", in: app)
        // Each tap brings the next tab into view.
        for tab in ["Cloud Sync", "Rsync", "Scrub"] { hittable(tab, in: app)?.tap(); sleep(1) }
        let row = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Sun at'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.tap()
        XCTAssertTrue(app.navigationBars["Scrub Schedule"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["Sunday"].isSelected)
        app.buttons["Wednesday"].tap()
        XCTAssertTrue(app.buttons["Wednesday"].isSelected)
        attach("ScrubForm", app)
        app.buttons["Cancel"].tap()
        app.buttons["Scrub Options"].tap()
        app.buttons["Resilver Priority"].tap()
        XCTAssertTrue(app.navigationBars["Resilver Priority"].waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        attach("ResilverForm", app)
    }

    @MainActor
    func testPermissions() {
        let app = launchDemo()
        open("Datasets", in: app)
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'media'")).firstMatch.tap()
        let link = app.buttons["Permissions"]
        scroll(to: link, in: app)
        link.tap()
        let edit = app.buttons["Edit Access List"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10), app.debugDescription)
        attach("Permissions", app)
        scroll(to: edit, in: app)
        edit.tap()
        XCTAssertTrue(app.navigationBars["Access List"].waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        attach("AccessList", app)
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'family'")).firstMatch.tap()
        XCTAssertTrue(app.textFields["entryAccount"].waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        attach("AccessEntry", app)
        app.navigationBars["family"].buttons.firstMatch.tap()
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Access List"].waitForNonExistence(timeout: 10))
        sleep(1)

        let preset = app.buttons["Start from a Preset"]
        scroll(to: preset, in: app)
        preset.tap()
        XCTAssertTrue(app.buttons["NFSv4 Restricted"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["NFSv4 Restricted"].tap()
        XCTAssertTrue(app.navigationBars["NFSv4 Restricted"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["NFSv4 Restricted"].waitForNonExistence(timeout: 10))
        sleep(1)

        let replace = app.buttons["Replace with Unix Permissions"]
        scroll(to: replace, in: app)
        replace.tap()
        let write = app.buttons["Group write"]
        XCTAssertTrue(write.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(write.isSelected)
        write.tap()
        XCTAssertTrue(write.isSelected)
        attach("UnixPermissions", app)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Permissions saved"].waitForExistence(timeout: 15), app.debugDescription)
    }

    @MainActor
    func testPoolManagement() {
        let app = launchDemo()
        open("Storage", in: app)
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'backup-pool'")).firstMatch.tap()
        let vdev = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Data' AND label CONTAINS 'disks'")).firstMatch
        scroll(to: vdev, in: app)
        vdev.tap()
        XCTAssertTrue(app.buttons["Add a Disk to the Mirror"].waitForExistence(timeout: 10), app.debugDescription)
        attach("Vdev", app)
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'sdf'")).firstMatch.tap()
        let offline = app.buttons["Take Offline"]
        scroll(to: offline, in: app)
        attach("PoolDisk", app)
        offline.tap()
        XCTAssertTrue(app.navigationBars["Take Disk Offline"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Take Offline"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Bring Online"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["Replace"].tap()
        let spare = app.buttons.containing(NSPredicate(format: "label CONTAINS 'sdg'")).firstMatch
        XCTAssertTrue(spare.waitForExistence(timeout: 10), app.debugDescription)
        spare.tap()
        attach("ReplaceDisk", app)
        app.navigationBars["Replace sdf"].buttons["Replace"].tap()
        XCTAssertTrue(app.navigationBars["Replace sdf"].waitForNonExistence(timeout: 15), app.debugDescription)
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1)
        app.navigationBars.buttons.firstMatch.tap()

        let export = app.buttons["Export or Destroy"]
        for _ in 0..<4 where !canTap(export, in: app) { app.swipeUp() }
        attach("PoolActions", app)
        export.tap()
        let bar = app.navigationBars["Export backup-pool"]
        XCTAssertTrue(app.staticTexts["SMB Share: media, private"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(bar.buttons["Export"].isEnabled)
        attach("ExportPool", app)
        let name = app.textFields["confirmName"]
        scroll(to: name, in: app)
        name.tap()
        name.typeText("backup-pool")
        bar.buttons["Export"].tap()

        // The page of a pool that is gone closes by itself.
        let add = app.buttons["Add Pool"]
        XCTAssertTrue(add.waitForExistence(timeout: 20), app.debugDescription)
        sleep(1)
        add.tap()
        app.buttons["Import Pool"].tap()
        XCTAssertTrue(app.staticTexts["backup-pool"].waitForExistence(timeout: 15), app.debugDescription)
        attach("ImportPool", app)
    }

    @MainActor
    func testCreatingAPool() {
        let app = launchDemo()
        open("Storage", in: app)
        app.buttons["Add Pool"].tap()
        app.buttons["Create Pool"].tap()
        let name = app.textFields["poolName"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), app.debugDescription)
        name.tap()
        name.typeText("fast")
        XCTAssertFalse(app.buttons["Review"].isEnabled)
        app.buttons["disks.data"].tap()
        for disk in ["sdg", "sdh"] { app.buttons.containing(NSPredicate(format: "label CONTAINS %@", disk)).firstMatch.tap() }
        attach("ChooseDisks", app)
        app.navigationBars["Data Disks"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["New Pool"].waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        attach("NewPool", app)
        app.buttons["Review"].tap()
        let create = app.buttons["Create Pool"]
        XCTAssertTrue(create.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(create.isEnabled)
        attach("ReviewPool", app)
        app.switches["Erase 2 disks"].switches.firstMatch.tap()
        XCTAssertTrue(create.isEnabled)
        create.tap()
        XCTAssertTrue(app.navigationBars["Review"].waitForNonExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(app.navigationBars["Storage"].exists, app.debugDescription)
    }

    @MainActor
    func testDriveEncryptionAndTier() {
        let app = launchDemo()
        open("Storage", in: app)
        hittable("Disks", in: app)?.tap()
        let disk = app.staticTexts["sdh"]
        scroll(to: disk, in: app)
        disk.tap()
        let unlock = app.buttons["Unlock"]
        scroll(to: unlock, in: app)
        attach("LockedDrive", app)
        unlock.tap()
        let form = app.navigationBars["Unlock sdh"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        form.buttons["Unlock"].tap()
        let problem = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Please specify a password'")).firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: 10), app.debugDescription)
        attach("UnlockDrive", app)
        form.buttons["Cancel"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 10))

        open("Datasets", in: app)
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'media'")).firstMatch.tap()
        let tier = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Storage Tier'")).firstMatch
        scroll(to: tier, in: app)
        tier.tap()
        let sheet = app.navigationBars["Storage Tier"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(sheet.buttons["Save"].isEnabled)
        app.switches["Move existing data too"].switches.firstMatch.tap()
        attach("StorageTier", app)
        sheet.buttons["Save"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), app.debugDescription)
    }

    @MainActor
    func testSMBShares() {
        let app = launchDemo()
        open("Shares", in: app)
        app.buttons["Manage SMB"].tap()
        app.buttons["Add Share"].tap()
        let form = app.navigationBars["New SMB Share"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(form.buttons["Create"].isEnabled)
        app.collectionViews.buttons["Browse"].firstMatch.tap()
        for folder in ["tank", "media"] {
            XCTAssertTrue(app.buttons[folder].waitForExistence(timeout: 10), app.debugDescription)
            app.buttons[folder].tap()
        }
        XCTAssertTrue(app.buttons["films"].waitForExistence(timeout: 10), app.debugDescription)
        attach("FolderPicker", app)
        app.buttons["Choose"].tap()
        sleep(1)
        XCTAssertEqual(app.textFields["shareName"].value as? String, "media")
        form.buttons["Create"].tap()
        XCTAssertTrue(app.staticTexts["error.name"].waitForExistence(timeout: 10), app.debugDescription)
        attach("SMBForm", app)
        form.buttons["Cancel"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 10))
        sleep(1)

        app.buttons["Manage SMB"].tap()
        app.buttons["SMB Settings"].tap()
        XCTAssertTrue(app.staticTexts["Workgroup"].waitForExistence(timeout: 10), app.debugDescription)
        attach("SMBSettings", app)
        app.navigationBars["SMB Settings"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["SMB Settings"].waitForNonExistence(timeout: 10))
        sleep(1)

        app.buttons["Manage SMB"].tap()
        app.buttons["Connected People"].tap()
        XCTAssertTrue(app.staticTexts["alex"].waitForExistence(timeout: 10), app.debugDescription)
        attach("SMBSessions", app)
        app.navigationBars["SMB Sessions"].buttons.firstMatch.tap()

        app.staticTexts["media"].tap()
        let access = app.buttons["Share Access"]
        XCTAssertTrue(access.waitForExistence(timeout: 10), app.debugDescription)
        attach("SMBShare", app)
        access.tap()
        XCTAssertTrue(app.staticTexts["alex"].waitForExistence(timeout: 10), app.debugDescription)
        attach("SMBAccess", app)
        app.navigationBars["Share Access"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Share Access"].waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testNVMe() {
        let app = launchDemo()
        open("Shares", in: app)
        hittable("NVMe-oF", in: app)?.tap()
        let menu = app.buttons["Manage NVMe-oF"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10), app.debugDescription)
        attach("NVMe", app)
        menu.tap()
        app.buttons["Add Subsystem"].tap()
        XCTAssertTrue(app.navigationBars["New Subsystem"].waitForExistence(timeout: 10), app.debugDescription)
        attach("NVMeSubsystemForm", app)
        app.navigationBars["New Subsystem"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["New Subsystem"].waitForNonExistence(timeout: 10))

        menu.tap()
        app.buttons["Hosts"].tap()
        app.buttons["Add Host"].tap()
        let form = app.navigationBars["New Host"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(form.buttons["Create"].isEnabled)
        app.descendants(matching: .any)["hostNQN"].firstMatch.tap()
        app.typeText("nqn.2014-08.org.nvmexpress:uuid:pc")
        app.buttons["Generate"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["SERVER KEY"].waitForExistence(timeout: 10) || app.staticTexts["Server Key"].exists, app.debugDescription)
        attach("NVMeHostForm", app)
        form.buttons["Create"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 10), app.debugDescription)
        attach("NVMeHosts", app)
        app.navigationBars["Hosts"].buttons.firstMatch.tap()

        XCTAssertTrue(menu.waitForExistence(timeout: 10), app.debugDescription)
        menu.tap()
        app.buttons["Ports"].tap()
        XCTAssertTrue(app.navigationBars["Ports"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons.containing(NSPredicate(format: "label CONTAINS '192.0.2.10'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Edit Port"].waitForExistence(timeout: 10), app.debugDescription)
        attach("NVMePortForm", app)
        app.navigationBars["Edit Port"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Edit Port"].waitForNonExistence(timeout: 10))
        app.navigationBars["Ports"].buttons.firstMatch.tap()

        app.staticTexts["fast-vms"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Add Namespace"].waitForExistence(timeout: 10), app.debugDescription)
        attach("NVMeSubsystem", app)
        app.buttons["Add Namespace"].tap()
        XCTAssertTrue(app.navigationBars["New Namespace"].waitForExistence(timeout: 10), app.debugDescription)
        attach("NVMeNamespaceForm", app)
    }

    @MainActor
    func testWebShareAndS3() {
        let app = launchDemo()
        open("Shares", in: app)
        hittable("WebShare", in: app)?.tap()
        let web = app.buttons["Manage WebShare"]
        XCTAssertTrue(web.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["documents"].waitForExistence(timeout: 10), app.debugDescription)
        attach("WebShare", app)
        web.tap()
        app.buttons["Add WebShare"].tap()
        XCTAssertTrue(app.navigationBars["New WebShare"].waitForExistence(timeout: 10), app.debugDescription)
        attach("WebShareForm", app)
        app.navigationBars["New WebShare"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["New WebShare"].waitForNonExistence(timeout: 10))
        web.tap()
        app.buttons["WebShare Settings"].tap()
        XCTAssertTrue(app.switches["Search inside shares"].waitForExistence(timeout: 10), app.debugDescription)
        attach("WebShareSettings", app)
        app.navigationBars["WebShare Settings"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["WebShare Settings"].waitForNonExistence(timeout: 10))
        web.tap()
        app.buttons["Find Files"].tap()
        XCTAssertTrue(app.textFields["fileName"].waitForExistence(timeout: 10), app.debugDescription)
        app.textFields["fileName"].tap()
        app.textFields["fileName"].typeText("report\n")
        XCTAssertTrue(app.staticTexts["report.pdf"].waitForExistence(timeout: 10), app.debugDescription)
        attach("FindFiles", app)
        app.navigationBars["Find Files"].buttons.firstMatch.tap()

        XCTAssertTrue(web.waitForExistence(timeout: 10), app.debugDescription)
        hittable("S3", in: app)?.tap()
        let s3 = app.buttons["Manage S3"]
        XCTAssertTrue(s3.waitForExistence(timeout: 10), app.debugDescription)
        attach("S3", app)
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'tank/backups'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Edit Bucket"].waitForExistence(timeout: 10), app.debugDescription)
        attach("S3BucketForm", app)
        app.navigationBars["Edit Bucket"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Edit Bucket"].waitForNonExistence(timeout: 10))
        s3.tap()
        app.buttons["S3 Settings"].tap()
        XCTAssertTrue(app.buttons["Add Address"].waitForExistence(timeout: 10), app.debugDescription)
        attach("S3Settings", app)
        app.navigationBars["S3 Settings"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["S3 Settings"].waitForNonExistence(timeout: 10))
        s3.tap()
        app.buttons["Access Keys"].tap()
        XCTAssertTrue(app.staticTexts["backup-job"].waitForExistence(timeout: 10), app.debugDescription)
        app.staticTexts["backup-job"].tap()
        let form = app.navigationBars["Edit Access Key"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        app.switches["Make a new secret"].switches.firstMatch.tap()
        attach("S3KeyForm", app)
        form.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["demo-secret-not-real"].waitForExistence(timeout: 10), app.debugDescription)
        attach("S3Secret", app)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["demo-secret-not-real"].waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testAccounts() {
        let app = launchDemo()
        open("Credentials", in: app)
        let menu = app.buttons["Manage Accounts"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["alex"].waitForExistence(timeout: 10), app.debugDescription)
        attach("Accounts", app)

        // The signed-in account cannot be deleted.
        app.staticTexts["admin"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10), app.debugDescription)
        attach("OwnAccount", app)
        for _ in 0..<3 where !canTap(app.buttons["Delete"], in: app) { app.swipeUp() }
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.alerts.staticTexts.containing(NSPredicate(format: "label CONTAINS 'signed in as admin'")).firstMatch.exists, app.debugDescription)
        app.alerts.buttons.firstMatch.tap()
        app.navigationBars["admin"].buttons.firstMatch.tap()

        XCTAssertTrue(app.staticTexts["alex"].waitForExistence(timeout: 10), app.debugDescription)
        app.staticTexts["alex"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10), app.debugDescription)
        attach("User", app)
        app.buttons["Edit"].tap()
        let edit = app.navigationBars["Edit User"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(edit.buttons["Save"].isEnabled)
        attach("UserForm", app)
        app.swipeUp()
        attach("UserForm--below", app)
        edit.buttons["Cancel"].tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 10))
        for _ in 0..<3 where !canTap(app.buttons["Replace Two-Factor Code"], in: app) { app.swipeUp() }
        app.buttons["Replace Two-Factor Code"].tap()
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["DEMOSECRETONLY"].waitForExistence(timeout: 10), app.debugDescription)
        attach("TwoFactor", app)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["DEMOSECRETONLY"].waitForNonExistence(timeout: 10))
        app.navigationBars["alex"].buttons.firstMatch.tap()

        XCTAssertTrue(menu.waitForExistence(timeout: 10), app.debugDescription)
        menu.tap()
        app.buttons["Add Group"].tap()
        XCTAssertTrue(app.navigationBars["New Group"].waitForExistence(timeout: 10), app.debugDescription)
        attach("GroupForm", app)
        app.navigationBars["New Group"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["New Group"].waitForNonExistence(timeout: 10))
        menu.tap()
        app.buttons["Privileges"].tap()
        XCTAssertTrue(app.staticTexts["Share managers"].waitForExistence(timeout: 10), app.debugDescription)
        app.staticTexts["Share managers"].tap()
        XCTAssertTrue(app.navigationBars["Edit Privilege"].waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        attach("PrivilegeForm", app)
        app.navigationBars["Edit Privilege"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Edit Privilege"].waitForNonExistence(timeout: 10))
        app.navigationBars["Privileges"].buttons.firstMatch.tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 10), app.debugDescription)
        menu.tap()
        app.buttons["API Keys"].tap()
        XCTAssertTrue(app.staticTexts["home-automation"].waitForExistence(timeout: 10), app.debugDescription)
        app.staticTexts["home-automation"].tap()
        let key = app.navigationBars["Edit API Key"]
        XCTAssertTrue(key.waitForExistence(timeout: 10), app.debugDescription)
        app.switches["Make a new key"].switches.firstMatch.tap()
        attach("APIKeyForm", app)
        key.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["7-demo-key-not-real"].waitForExistence(timeout: 10), app.debugDescription)
        attach("APIKey", app)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["7-demo-key-not-real"].waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testTaskForms() {
        let app = launchDemo()
        open("Data Protection", in: app)
        let row = app.staticTexts["tank/media"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.tap()
        let form = app.navigationBars["Edit Snapshot Task"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(form.buttons["Save"].isEnabled)
        attach("SnapshotTask", app)
        app.switches["Include child datasets"].firstMatch.switches.firstMatch.tap()
        let keep = app.switches["Still delete them on time"]
        scroll(to: keep, in: app)
        attach("SnapshotTaskRetention", app)
        form.buttons["Save"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 10), app.debugDescription)

        hittable("Rsync", in: app)?.tap()
        app.buttons["Add Task"].tap()
        XCTAssertTrue(app.navigationBars["New Rsync Task"].waitForExistence(timeout: 10), app.debugDescription)
        attach("RsyncForm", app)
        app.swipeUp()
        attach("RsyncForm-below", app)
        app.navigationBars["New Rsync Task"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["New Rsync Task"].waitForNonExistence(timeout: 10))

        hittable("VMware", in: app)?.tap()
        XCTAssertTrue(app.staticTexts["vms on esxi.example.test"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Add Task"].tap()
        XCTAssertTrue(app.navigationBars["New VMware Snapshot"].waitForExistence(timeout: 10), app.debugDescription)
        attach("VMwareForm", app)
    }

    @MainActor
    func testReplicationAndCloudForms() {
        let app = launchDemo()
        open("Data Protection", in: app)
        hittable("Replication", in: app)?.tap()
        app.staticTexts["Offsite copy"].firstMatch.tap()
        app.buttons["Task Actions"].tap()
        app.buttons["Edit"].tap()
        let edit = app.navigationBars["Edit Replication Task"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(edit.buttons["Save"].isEnabled)
        for part in 1...4 { attach("ReplicationForm\(part)", app); app.swipeUp() }
        edit.buttons["Cancel"].tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 10))
        attach("ReplicationDetail", app)
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(app.buttons["Add Task"].waitForExistence(timeout: 10))
        hittable("Cloud Sync", in: app)?.tap()
        app.buttons["Add Task"].tap()
        let form = app.navigationBars["New Cloud Sync Task"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(form.buttons["Create"].isEnabled)
        for part in 1...3 { attach("CloudForm\(part)", app); app.swipeUp() }
        form.buttons["Cancel"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 10))

        hittable("TrueCloud", in: app)?.tap()
        XCTAssertTrue(app.staticTexts["Documents"].waitForExistence(timeout: 10), app.debugDescription)
        app.staticTexts["Documents"].tap()
        XCTAssertTrue(app.staticTexts["demo-nas"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        attach("TrueCloud", app)
        app.staticTexts["demo-nas"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["taxes.pdf"].waitForExistence(timeout: 10), app.debugDescription)
        app.staticTexts["taxes.pdf"].tap()
        XCTAssertTrue(app.staticTexts["1 chosen."].waitForExistence(timeout: 5), app.debugDescription)
        attach("TrueCloudRestore", app)
    }

    @MainActor
    func testCloudCredentials() {
        let app = launchDemo()
        open("Credentials", in: app)
        app.buttons["SSH"].firstMatch.swipeLeft()
        hittable("Cloud", in: app)?.tap()
        XCTAssertTrue(app.staticTexts["Demo bucket"].waitForExistence(timeout: 10), app.debugDescription)
        attach("CloudCredentials", app)
        app.staticTexts["Demo bucket"].tap()
        XCTAssertTrue(app.navigationBars["Edit Cloud Credential"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Check"].tap()
        XCTAssertTrue(app.staticTexts["The service accepted it."].waitForExistence(timeout: 10), app.debugDescription)
        attach("CloudCredentialForm", app)
    }

    @MainActor
    func testInstallAndManageApps() {
        let app = launchDemo()
        open("Apps", in: app)
        app.buttons["Manage Apps"].tap()
        app.buttons["Install Apps"].tap()
        XCTAssertTrue(app.staticTexts["Home Assistant"].waitForExistence(timeout: 10), app.debugDescription)
        attach("AppCatalog", app)
        app.staticTexts["Home Assistant"].tap()
        app.buttons["Install"].firstMatch.tap()
        let form = app.navigationBars["Install"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        let title = app.textFields["Server name"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(form.buttons["Install"].isEnabled)
        attach("AppInstall", app)
        title.tap()
        title.typeText("Den\n")
        XCTAssertTrue(form.buttons["Install"].isEnabled, app.debugDescription)
        app.swipeUp()
        app.buttons["Add Folder"].tap()
        attach("AppInstall-below", app)
        XCTAssertFalse(form.buttons["Install"].isEnabled, "The new folder has no path yet")
        app.staticTexts["New Folder"].tap()
        XCTAssertTrue(app.textFields["folder"].waitForExistence(timeout: 10), app.debugDescription)
        app.textFields["folder"].tap()
        app.textFields["folder"].typeText("/mnt/tank/media")
        attach("AppFolder", app)
        app.navigationBars["Folder"].buttons.firstMatch.tap()
        form.buttons["Install"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 20), app.debugDescription)
    }

    @MainActor
    func testAppUpgradeLogsAndDeletion() {
        let app = launchDemo()
        open("Apps", in: app)
        app.staticTexts["jellyfin"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["CPU, 12%"].waitForExistence(timeout: 15), app.debugDescription)
        attach("AppDetail", app)
        app.buttons["Upgrade"].tap()
        XCTAssertTrue(app.navigationBars["Upgrade jellyfin"].waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        attach("AppUpgrade", app)
        app.navigationBars["Upgrade jellyfin"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Upgrade jellyfin"].waitForNonExistence(timeout: 10))
        app.buttons["App Actions"].tap()
        app.buttons["Delete"].tap()
        let form = app.navigationBars["Delete jellyfin"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)   // a tap while the sheet still moves can miss
        app.switches["Delete its data"].firstMatch.switches.firstMatch.tap()
        XCTAssertTrue(app.textFields["Type jellyfin to confirm"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(form.buttons["Delete"].isEnabled, "Destroying data needs the name typed")
        attach("AppDelete", app)
        form.buttons["Cancel"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 10))
        let container = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Running, jellyfin/'")).firstMatch
        scroll(to: container, in: app)
        container.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Playback started'")).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        attach("AppLog", app)
    }

    @MainActor
    func testVirtualMachines() {
        let app = launchDemo()
        open("Virtual Machines", in: app)
        app.staticTexts["homeassistant"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Open Display"].waitForExistence(timeout: 10), app.debugDescription)
        attach("VMDetail", app)
        app.buttons["Force Power Off"].tap()
        XCTAssertTrue(app.navigationBars["Force Power Off"].waitForExistence(timeout: 10), app.debugDescription)
        app.navigationBars["Force Power Off"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Force Power Off"].waitForNonExistence(timeout: 10))
        let add = app.buttons["Add Device"]
        scroll(to: add, in: app)
        attach("VMDetail-below", app)
        sleep(1)   // a tap while the page still moves only stops it
        add.tap()
        app.buttons["USB Device"].tap()
        XCTAssertTrue(app.navigationBars["New USB Device"].waitForExistence(timeout: 10), app.debugDescription)
        attach("VMDevice", app)
        app.navigationBars["New USB Device"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["New USB Device"].waitForNonExistence(timeout: 10))
        app.buttons["VM Actions"].tap()
        app.buttons["Log"].tap()
        XCTAssertTrue(app.navigationBars["homeassistant Log"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["homeassistant Log"].waitForNonExistence(timeout: 10))
        app.buttons["VM Actions"].tap()
        app.buttons["Delete"].tap()
        let form = app.navigationBars["Delete homeassistant"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        app.textFields["confirmName"].tap()
        app.textFields["confirmName"].typeText("homeassistant")
        XCTAssertFalse(form.buttons["Delete"].isEnabled, "It is still running")
        attach("VMDelete", app)
    }

    @MainActor
    func testNewVirtualMachine() {
        let app = launchDemo()
        open("Virtual Machines", in: app)
        app.buttons["New Virtual Machine"].tap()
        let form = app.navigationBars["New Virtual Machine"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        app.textFields["Name"].tap()
        app.textFields["Name"].typeText("web\n")
        attach("NewVM", app)
        XCTAssertFalse(form.buttons["Create"].isEnabled, "The display needs a password")
        let password = app.secureTextFields["displayPassword"]
        scroll(to: password, in: app)
        attach("NewVM-below", app)
        password.tap()
        password.typeText("demo-only")
        XCTAssertTrue(form.buttons["Create"].isEnabled, app.debugDescription)
        form.buttons["Create"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 20), app.debugDescription)
    }

    @MainActor
    func testContainers() {
        let app = launchDemo()
        open("Containers", in: app)
        app.staticTexts["pihole"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["CPU, 4%"].waitForExistence(timeout: 15), app.debugDescription)
        attach("ContainerDetail", app)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Manage Containers"].tap()
        app.buttons["New Container"].tap()
        let form = app.navigationBars["New Container"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        app.staticTexts["Image"].tap()
        XCTAssertTrue(app.staticTexts["Debian trixie"].waitForExistence(timeout: 10), app.debugDescription)
        attach("ContainerImages", app)
        app.staticTexts["Debian trixie"].tap()
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        app.textFields["Name"].tap()
        app.textFields["Name"].typeText("web")
        attach("NewContainer", app)
        form.buttons["Create"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 20), app.debugDescription)
    }

    @MainActor
    func testSystemUpdateAndBoot() {
        let app = launchDemo()
        open("System", in: app)
        hittable("Update", in: app)?.tap()
        let install = app.buttons["Install 27.0.1"]
        XCTAssertTrue(install.waitForExistence(timeout: 10), app.debugDescription)
        attach("Update", app)
        install.tap()
        let form = app.navigationBars["Install 27.0.1"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(form.buttons["Install"].isEnabled)
        app.switches["I have a backup of the configuration"].switches.firstMatch.tap()
        attach("InstallUpdate", app)
        form.buttons["Install"].tap()
        // The closing form still covers the page, and a tap would miss.
        XCTAssertTrue(form.waitForNonExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(app.buttons["Restart Now"].waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        app.buttons["Restart Now"].tap()
        XCTAssertTrue(app.navigationBars["Restart Server"].waitForExistence(timeout: 10), app.debugDescription)
        attach("Restart", app)
        app.navigationBars["Restart Server"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Restart Server"].waitForNonExistence(timeout: 10))

        hittable("Boot Envs", in: app)?.tap()
        XCTAssertTrue(app.buttons["Actions for 25.10.3"].waitForExistence(timeout: 10), app.debugDescription)
        attach("BootEnvironments", app)
        app.buttons["Actions for 25.10.3"].tap()
        XCTAssertTrue(app.buttons["Use at Next Start"].waitForExistence(timeout: 5), app.debugDescription)
        attach("BootEnvironmentMenu", app)
        app.buttons["Clone"].tap()
        XCTAssertTrue(app.navigationBars["Clone 25.10.3"].waitForExistence(timeout: 10), app.debugDescription)
        app.navigationBars["Clone 25.10.3"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Clone 25.10.3"].waitForNonExistence(timeout: 10))
        app.buttons["Boot Disks"].tap()
        XCTAssertTrue(app.staticTexts["nvme0n1"].waitForExistence(timeout: 10), app.debugDescription)
        attach("BootDisks", app)
    }

    @MainActor
    func testSystemSettings() {
        let app = launchDemo()
        open("System", in: app)
        hittable("Settings", in: app)?.tap()
        XCTAssertTrue(app.buttons["Web Interface"].waitForExistence(timeout: 10), app.debugDescription)
        attach("SystemSettings", app)
        for (row, title) in [("Web Interface", "Web Interface"), ("Region and Usage Reports", "Region and Usage"), ("Console and Messages", "Console"), ("System Log", "System Log"),
                             ("Kernel", "Kernel"), ("System Dataset", "System Dataset"), ("Self-Encrypting Disks", "Self-Encrypting Disks"), ("Key Server (KMIP)", "Key Server (KMIP)"),
                             ("Isolated GPUs", "Isolated GPUs"), ("Shut Down", "Shut Down Server")] {
            for _ in 0..<5 where !canTap(app.buttons[row], in: app) { app.swipeUp() }
            app.buttons[row].tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), app.debugDescription)
            sleep(1)
            attach("Settings-\(row)", app)
            app.navigationBars[title].buttons["Cancel"].tap()
            XCTAssertTrue(app.navigationBars[title].waitForNonExistence(timeout: 10))
        }
        for _ in 0..<5 where !canTap(app.buttons["Time Servers"], in: app, below: 180) { app.swipeDown() }
        for (page, item) in [("Time Servers", "0.pool.ntp.org"), ("Cron Jobs", "Clean up downloads"), ("Startup and Shutdown Scripts", "Say hello"), ("Tunables", "net.core.somaxconn")] {
            app.buttons[page].tap()
            XCTAssertTrue(app.staticTexts[item].waitForExistence(timeout: 10), app.debugDescription)
            attach("Settings-\(page)", app)
            app.staticTexts[item].tap()
            let cancel = app.buttons["Cancel"].firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout: 10), app.debugDescription)
            sleep(1)
            attach("Settings-\(page)-Form", app)
            cancel.tap()
            XCTAssertTrue(cancel.waitForNonExistence(timeout: 10))
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons[page].waitForExistence(timeout: 10))
        }
        // A row behind the tabs counts as visible, but a tap there changes the tab.
        for _ in 0..<5 where app.buttons["Configuration File"].frame.minY < 180 { app.swipeDown(); sleep(1) }
        app.buttons["Configuration File"].tap()
        XCTAssertTrue(app.buttons["Save to Files"].waitForExistence(timeout: 10), app.debugDescription)
        attach("ConfigurationFile", app)
        app.buttons["Reset to Defaults"].tap()
        XCTAssertTrue(app.staticTexts["Reset Configuration"].waitForExistence(timeout: 10) || app.navigationBars["Reset Configuration"].exists, app.debugDescription)
        attach("ConfigurationReset", app)
    }

    @MainActor
    func testServiceSettings() {
        let app = launchDemo()
        open("Services", in: app)
        for name in ["SSH", "FTP", "SNMP", "UPS"] {
            let menu = app.buttons["Actions for \(name)"]
            XCTAssertTrue(menu.waitForExistence(timeout: 10), app.debugDescription)
            for _ in 0..<4 where !canTap(menu, in: app) { app.swipeUp() }
            menu.tap()
            XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5), app.debugDescription)
            if name == "SSH" { attach("ServiceMenu", app) }
            app.buttons["Settings"].tap()
            let form = app.navigationBars["\(name) Settings"]
            XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
            sleep(1)
            attach("Service-\(name)", app)
            app.swipeUp()
            attach("Service-\(name)-below", app)
            form.buttons["Cancel"].tap()
            XCTAssertTrue(form.waitForNonExistence(timeout: 10))
        }
    }

    @MainActor
    func testNotifications() {
        let app = launchDemo()
        open("System", in: app)
        hittable("Settings", in: app)?.tap()
        app.buttons["Email"].tap()
        let email = app.navigationBars["Email"]
        XCTAssertTrue(email.waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        attach("Email", app)
        for _ in 0..<4 where !canTap(app.buttons["Send Test Message"], in: app) { app.swipeUp() }
        app.buttons["Send Test Message"].tap()
        XCTAssertTrue(app.staticTexts["Sent."].waitForExistence(timeout: 20), app.debugDescription)
        email.buttons["Cancel"].tap()
        XCTAssertTrue(email.waitForNonExistence(timeout: 10))
        app.buttons["Alert Services"].tap()
        XCTAssertTrue(app.staticTexts["Family chat"].waitForExistence(timeout: 10), app.debugDescription)
        app.staticTexts["Family chat"].tap()
        let test = app.buttons["Send Test Alert"]
        XCTAssertTrue(test.waitForExistence(timeout: 10), app.debugDescription)
        attach("AlertService", app)
        for _ in 0..<4 where !canTap(test, in: app) { app.swipeUp() }
        test.tap()
        XCTAssertTrue(app.staticTexts["Sent. Check that it arrived."].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(test.waitForNonExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Alert Rules"].tap()
        XCTAssertTrue(app.staticTexts["Certificate Has Expired"].waitForExistence(timeout: 10), app.debugDescription)
        attach("AlertRules", app)
    }

    @MainActor
    func testCertificates() {
        let app = launchDemo()
        open("Credentials", in: app)
        hittable("Certs", in: app)?.tap()
        XCTAssertTrue(app.staticTexts["demo-cert"].waitForExistence(timeout: 10), app.debugDescription)
        attach("Certificates", app)
        app.staticTexts["demo-cert"].tap()
        XCTAssertTrue(app.buttons["Save Private Key"].waitForExistence(timeout: 10), app.debugDescription)
        attach("Certificate", app)
        app.navigationBars.buttons.firstMatch.tap()
        app.staticTexts["demo-request"].tap()
        app.buttons["Get Certificate with ACME"].tap()
        XCTAssertTrue(app.navigationBars["Get Certificate"].waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        attach("CertificateACME", app)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Get Certificate"].waitForNonExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        for (item, title) in [("Import Certificate", "CertificateImport"), ("New Signing Request", "CertificateRequest")] {
            app.buttons["Add Certificate"].tap()
            app.buttons[item].tap()
            XCTAssertTrue(app.navigationBars[item].waitForExistence(timeout: 10), app.debugDescription)
            attach(title, app)
            app.buttons["Cancel"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars[item].waitForNonExistence(timeout: 10))
        }
    }

    @MainActor
    func testTemperaturesFollowTheChosenUnit() {
        let app = launchDemo("-temperatureUnit", "fahrenheit")
        open("Storage", in: app)
        hittable("Disks", in: app)?.tap()
        // The demo disk sda is at 34 degrees Celsius.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '93°F'")).firstMatch.waitForExistence(timeout: 10)
            || app.buttons.matching(NSPredicate(format: "label CONTAINS '93°F'")).firstMatch.exists, app.debugDescription)
        attach("DisksFahrenheit", app)
        open("Reporting", in: app)
        for _ in 0..<6 where !canTap(app.staticTexts["CPU Temperature"], in: app) { app.swipeUp() }
        attach("ReportingFahrenheit", app)
    }

    @MainActor
    func testAuditAndGraphs() {
        let app = launchDemo()
        open("System", in: app)
        hittable("Audit", in: app)?.tap()
        let first = app.staticTexts["Authentication"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10), app.debugDescription)
        attach("AuditLog", app)
        first.tap()
        XCTAssertTrue(app.staticTexts["Address, 192.0.2.50"].waitForExistence(timeout: 10), app.debugDescription)
        attach("AuditEntry", app)
        app.navigationBars.buttons.firstMatch.tap()
        let actions = app.buttons["Audit Log Actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertLessThan(actions.frame.minX, app.buttons["activity"].firstMatch.frame.minX, "The activity button comes last on every page")
        actions.tap()
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForNonExistence(timeout: 10))
        hittable("Update", in: app)?.tap()
        XCTAssertTrue(actions.waitForNonExistence(timeout: 10), "The audit log's menu belongs to its own tab")
        open("Reporting", in: app)
        for _ in 0..<8 where !canTap(app.buttons["All Graphs"], in: app) { app.swipeUp() }
        app.buttons["All Graphs"].tap()
        XCTAssertTrue(app.staticTexts["Disk I/O"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["UPS Voltage"].exists)
        attach("AllGraphs", app)
        app.staticTexts["Disk I/O"].tap()
        XCTAssertTrue(app.staticTexts["Average"].waitForExistence(timeout: 10), app.debugDescription)
        attach("Graph", app)
    }

    @MainActor
    func testTrueNASServices() {
        let app = launchDemo()
        open("System", in: app)
        hittable("Settings", in: app)?.tap()
        for (name, content) in [("TrueNAS Connect", "Link to Your Account"), ("License", "Add License"), ("Support", "Contact Support")] {
            for _ in 0..<5 where !canTap(app.buttons[name], in: app) { app.swipeUp() }
            app.buttons[name].tap()
            XCTAssertTrue(app.buttons[content].waitForExistence(timeout: 10), app.debugDescription)
            attach(name.replacingOccurrences(of: " ", with: ""), app)
            app.navigationBars.buttons.firstMatch.tap()
        }
    }

    @MainActor
    func testShell() {
        let app = launchDemo()
        open("Shell", in: app)
        let terminal = app.descendants(matching: .any)["terminal"].firstMatch
        XCTAssertTrue(terminal.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        app.typeText("pools\n")
        let shows = expectation(for: NSPredicate(format: "value CONTAINS 'ONLINE'"), evaluatedWith: terminal)
        wait(for: [shows], timeout: 10)
        attach("Shell", app)
        app.typeText("exit\n")
        XCTAssertTrue(app.buttons["Connect Again"].waitForExistence(timeout: 10), app.debugDescription)
    }

    @MainActor
    func testFiles() {
        let app = launchDemo()
        open("Files", in: app)
        for folder in ["tank", "media"] {
            XCTAssertTrue(app.staticTexts[folder].waitForExistence(timeout: 10), app.debugDescription)
            app.staticTexts[folder].tap()
        }
        XCTAssertTrue(app.staticTexts["installer.iso"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts[".hidden"].exists)
        attach("Files", app)
        app.staticTexts["installer.iso"].tap()
        XCTAssertTrue(app.staticTexts["Permissions, rw-r--r--"].waitForExistence(timeout: 10), app.debugDescription)
        attach("FileDetails", app)
    }

    @MainActor
    func testNetworkChanges() {
        let app = launchDemo()
        open("Network", in: app)
        app.buttons["Add Interface"].tap()
        let form = app.navigationBars["New Interface"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        let member = app.switches["enp2s0"]
        XCTAssertTrue(member.waitForExistence(timeout: 10), app.debugDescription)
        member.switches.firstMatch.tap()
        attach("NewInterface", app)
        form.buttons["Save"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["br0"].waitForExistence(timeout: 10), app.debugDescription)
        attach("NetworkWaiting", app)
        app.buttons["Test Changes"].tap()
        let losses = app.navigationBars["Before Testing"]
        XCTAssertTrue(losses.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.textFields["Required"].waitForExistence(timeout: 5) || app.staticTexts["Gateway"].exists)
        sleep(1)
        attach("NetworkLosses", app)
        losses.buttons["Test"].tap()
        XCTAssertTrue(app.buttons["Keep Changes"].waitForExistence(timeout: 10), app.debugDescription)
        attach("NetworkTesting", app)
        app.buttons["Keep Changes"].tap()
        XCTAssertTrue(app.buttons["Keep Changes"].waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["br0"].exists)

        app.staticTexts["enp1s0"].firstMatch.tap()
        app.buttons["Interface Actions"].tap()
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.staticTexts["192.0.2.10/24"].waitForExistence(timeout: 10), app.debugDescription)
        attach("EditInterface", app)
        app.navigationBars["Edit enp1s0"].buttons["Cancel"].tap()
    }

    @MainActor
    func testNetworkSettingsRoutesAndIPMI() {
        let app = launchDemo()
        open("Network", in: app)
        hittable("Config", in: app)?.tap()
        app.buttons["Edit Network Settings"].tap()
        XCTAssertTrue(app.staticTexts["Hostname"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        attach("NetworkSettings", app)
        app.navigationBars["Network Settings"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Network Settings"].waitForNonExistence(timeout: 10))
        hittable("Routes", in: app)?.tap()
        XCTAssertTrue(app.staticTexts["198.51.100.0/24"].waitForExistence(timeout: 10), app.debugDescription)
        attach("StaticRoutes", app)
        app.buttons["Routes in Use"].tap()
        XCTAssertTrue(app.staticTexts["Everything else"].waitForExistence(timeout: 10), app.debugDescription)
        attach("RoutesInUse", app)
        app.navigationBars.buttons.firstMatch.tap()
        hittable("IPMI", in: app)?.tap()
        XCTAssertTrue(app.staticTexts["Address, 192.0.2.9"].waitForExistence(timeout: 10), app.debugDescription)
        attach("IPMI", app)
        for _ in 0..<4 where !canTap(app.buttons["Read Events"], in: app) { app.swipeUp() }
        app.buttons["Read Events"].tap()
        XCTAssertTrue(app.staticTexts["PS2 Status: Power Supply input lost"].waitForExistence(timeout: 20), app.debugDescription)
        attach("IPMIEvents", app)
    }

    @MainActor
    func testSSHConnections() {
        let app = launchDemo()
        open("Credentials", in: app)
        hittable("SSH", in: app)?.tap()
        XCTAssertTrue(app.staticTexts["Backup server"].waitForExistence(timeout: 10), app.debugDescription)
        attach("SSH", app)
        app.buttons["Add Connection"].tap()
        let form = app.navigationBars["New SSH Connection"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        app.textFields["connectionName"].tap()
        app.textFields["connectionName"].typeText("Second")
        XCTAssertFalse(form.buttons["Create"].isEnabled)
        attach("SSHForm", app)
        form.buttons["Cancel"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 10))
        app.staticTexts["Backup server"].tap()
        XCTAssertTrue(app.navigationBars["SSH Connection"].waitForExistence(timeout: 10), app.debugDescription)
        attach("SSHConnection", app)
    }

    @MainActor
    func testDirectoryServices() {
        let app = launchDemo()
        open("Credentials", in: app)
        hittable("Directory", in: app)?.tap()
        let joinButton = app.buttons["Join a Directory"]
        XCTAssertTrue(joinButton.waitForExistence(timeout: 10), app.debugDescription)
        attach("Directory", app)
        joinButton.tap()
        let form = app.navigationBars["Join a Directory"]
        XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(form.buttons["Join"].isEnabled)
        app.textFields["Domain"].tap()
        app.textFields["Domain"].typeText("example.test")
        app.textFields["directoryUser"].tap()
        app.textFields["directoryUser"].typeText("administrator")
        app.secureTextFields["directoryPassword"].tap()
        app.secureTextFields["directoryPassword"].typeText("demo-only")
        attach("DirectoryForm", app)
        form.buttons["Join"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Status, Working"].waitForExistence(timeout: 10), app.debugDescription)
        attach("DirectoryJoined", app)
        app.buttons["Leave Domain"].tap()
        XCTAssertTrue(app.navigationBars["Leave Domain"].waitForExistence(timeout: 10), app.debugDescription)
        attach("DirectoryLeave", app)
        sleep(2)   // long enough for iOS to offer to save the password, which would cover the page
        app.navigationBars["Leave Domain"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Leave Domain"].waitForNonExistence(timeout: 10))
        app.buttons["Realms"].tap()
        XCTAssertTrue(app.staticTexts["EXAMPLE.TEST"].waitForExistence(timeout: 10), app.debugDescription)
        attach("KerberosRealms", app)
    }

    @MainActor
    func testISCSI() {
        let app = launchDemo()
        open("Shares", in: app)
        hittable("iSCSI", in: app)?.tap()
        XCTAssertTrue(app.buttons["Manage iSCSI"].waitForExistence(timeout: 10), app.debugDescription)
        attach("ISCSI", app)
        app.buttons["Manage iSCSI"].tap()
        attach("ISCSIMenu", app)
        app.buttons["Guided Setup"].tap()
        let setup = app.navigationBars["Set Up iSCSI"]
        XCTAssertTrue(setup.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(setup.buttons["Create"].isEnabled)
        app.textFields["setupName"].tap()
        app.textFields["setupName"].typeText("backup")
        attach("ISCSISetup", app)
        XCTAssertTrue(setup.buttons["Create"].isEnabled, app.debugDescription)
        setup.buttons["Create"].tap()
        XCTAssertTrue(setup.waitForNonExistence(timeout: 20), app.debugDescription)
        sleep(1)

        for (item, title) in [("Portals", "Portals"), ("Initiator Groups", "Initiator Groups"), ("CHAP Accounts", "CHAP Accounts"), ("Sessions", "iSCSI Sessions")] {
            app.buttons["Manage iSCSI"].tap()
            app.buttons[item].tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), app.debugDescription)
            sleep(1)
            attach("ISCSI-\(item)", app)
            if item == "CHAP Accounts" {
                app.buttons.containing(NSPredicate(format: "label CONTAINS 'hypervisor'")).firstMatch.tap()
                let form = app.navigationBars["Edit CHAP Account"]
                XCTAssertTrue(form.waitForExistence(timeout: 10), app.debugDescription)
                attach("ISCSIAccount", app)
                form.buttons["Cancel"].tap()
                XCTAssertTrue(form.waitForNonExistence(timeout: 10))
            }
            app.navigationBars[title].buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons["Manage iSCSI"].waitForExistence(timeout: 10), app.debugDescription)
        }

        app.staticTexts["vmstore"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["LUN 0"].waitForExistence(timeout: 10), app.debugDescription)
        attach("ISCSITarget", app)
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.navigationBars["Edit Target"].waitForExistence(timeout: 10), app.debugDescription)
        attach("ISCSITargetForm", app)
        app.navigationBars["Edit Target"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Edit Target"].waitForNonExistence(timeout: 10))
        app.navigationBars["vmstore"].buttons.firstMatch.tap()

        XCTAssertTrue(app.staticTexts["spare-disk"].waitForExistence(timeout: 10), app.debugDescription)
        app.staticTexts["spare-disk"].tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10), app.debugDescription)
        attach("ISCSIExtent", app)
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.navigationBars["Edit Extent"].waitForExistence(timeout: 10), app.debugDescription)
        attach("ISCSIExtentForm", app)
    }

    @MainActor
    func testNFSExports() {
        let app = launchDemo()
        open("Shares", in: app)
        hittable("NFS", in: app)?.tap()
        let row = app.staticTexts["/mnt/tank/media"].firstMatch
        app.buttons["Manage NFS"].tap()
        app.buttons["NFS Settings"].tap()
        let settings = app.navigationBars["NFS Settings"]
        XCTAssertTrue(app.switches["NFSv4"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(settings.buttons["Save"].isEnabled)
        app.switches["NFSv3"].switches.firstMatch.tap()
        XCTAssertTrue(settings.buttons["Save"].isEnabled)
        attach("NFSSettings", app)
        settings.buttons["Save"].tap()
        XCTAssertTrue(settings.waitForNonExistence(timeout: 10), app.debugDescription)
        sleep(1)

        app.buttons["Manage NFS"].tap()
        app.buttons["Connected Clients"].tap()
        XCTAssertTrue(app.staticTexts["192.0.2.61"].waitForExistence(timeout: 10), app.debugDescription)
        attach("NFSClients", app)
        app.navigationBars["NFS Clients"].buttons.firstMatch.tap()

        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        app.buttons.containing(NSPredicate(format: "label CONTAINS '192.0.2.0/24'")).firstMatch.tap()
        let edit = app.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10), app.debugDescription)
        attach("NFSExport", app)
        edit.tap()
        XCTAssertTrue(app.navigationBars["Edit Export"].waitForExistence(timeout: 10), app.debugDescription)
        attach("NFSForm", app)
        app.navigationBars["Edit Export"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Edit Export"].waitForNonExistence(timeout: 10))
    }

    // MARK: - Every page, for looking at

    @MainActor
    func testPagesOfDataSections() {
        let app = launchDemo()
        pages("Storage", tabs: ["Pools", "Disks"], details: ["Pools": ["tank"], "Disks": ["sda"]], in: app)
        pages("Datasets", details: ["": ["media"]], in: app)
        pages("Shares", tabs: ["SMB", "NFS", "iSCSI"], in: app)
        pages("Data Protection", tabs: ["Snapshots", "Replication", "Cloud Sync", "Rsync", "Scrub"],
              details: ["Replication": ["Offsite copy"], "Cloud Sync": ["Photos to cloud"]], in: app)
    }

    @MainActor
    func testPagesOfSystemSections() {
        let app = launchDemo()
        pages("Network", tabs: ["Interfaces", "Config", "Routes", "IPMI"], details: ["Interfaces": ["enp1s0"]], in: app)
        pages("Credentials", tabs: ["Users", "Certs"], in: app)
        pages("Services", in: app)
        pages("Reporting", in: app)
        pages("System", tabs: ["Alerts", "Boot Envs", "Audit", "Update", "Settings"], in: app)
        pages("App Settings", in: app)
    }

    @MainActor
    func testPagesOfWorkloadsAndDashboard() {
        let app = launchDemo()
        pages("Dashboard", details: ["": ["CPU", "RAM", "demo-nas"]], in: app)
        pages("Apps", details: ["": ["jellyfin"]], in: app)
        pages("Virtual Machines", details: ["": ["homeassistant"]], in: app)
        pages("Containers", in: app)
        app.tabBars.buttons["Browse"].tap()
        sleep(1)
        attach("P-Browse", app)
        app.buttons["activity"].firstMatch.tap()
        sleep(1)
        attach("P-Activity-Jobs", app)
        app.segmentedControls.buttons["Alerts"].tap()
        sleep(1)
        attach("P-Activity-Alerts", app)
    }

    /// Every section with the sidebar, then upright. Only an iPad has either.
    @MainActor
    func testPagesOnIPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "For an iPad")
        defer { XCUIDevice.shared.orientation = .portrait }
        let details = ["Dashboard": ["CPU"], "Storage": ["tank"], "Datasets": ["media"], "Shares": ["media"], "Network": ["enp1s0"],
                       "Apps": ["jellyfin"], "Virtual Machines": ["homeassistant"]]
        for (orientation, suffix) in [(UIDeviceOrientation.landscapeLeft, ""), (.portrait, "-upright")] {
            XCUIDevice.shared.orientation = orientation
            let app = launchDemo()
            for screen in screens {
                openInSidebar(screen, in: app)
                sleep(1)
                attach("I-\(screen)\(suffix)", app)
                for detail in details[screen] ?? [] {
                    guard let row = hittable(detail, in: app) else { XCTFail("No \(detail) on \(screen)\(suffix)"); continue }
                    row.tap()
                    sleep(1)
                    attach("I-\(screen)-\(detail)\(suffix)", app)
                    let back = app.buttons["BackButton"].firstMatch
                    if back.exists { back.tap() } else if app.buttons["Cancel"].firstMatch.exists { app.buttons["Cancel"].firstMatch.tap() }
                    sleep(1)
                }
            }
            app.buttons["activity"].firstMatch.tap()
            sleep(1)
            attach("I-Activity\(suffix)", app)
        }
    }

    @MainActor
    private func openInSidebar(_ screen: String, in app: XCUIApplication) {
        // Only sections have an icon: "System" is also the name of a group.
        let row = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@ AND identifier != ''", screen)).firstMatch
        for attempt in 0..<8 {
            if row.exists, row.frame.minY > 80, row.frame.maxY < app.frame.maxY - 10 { row.tap(); return }
            if !app.cells["magnifyingglass"].exists, !row.exists {
                let toggle = app.buttons.matching(NSPredicate(format: "identifier ==[c] 'ToggleSidebar'")).firstMatch
                if toggle.exists { toggle.tap(); sleep(1); continue }
            }
            let middle = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 140, dy: 450))
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: attempt < 4 ? -200 : 300)))
            sleep(1)
        }
        XCTFail("No way to reach \(screen): \(app.debugDescription)")
    }

    @MainActor
    private func launchDemo(_ more: String...) -> XCUIApplication {
        let app = quietApp()
        app.launchArguments = ["-demoMode", "YES"] + more
        app.launch()
        return app
    }

    /// Captures a section: each tab, what is below the fold, and the named detail pages.
    @MainActor
    private func pages(_ screen: String, tabs: [String] = [""], details: [String: [String]] = [:],
                       in app: XCUIApplication) {
        open(screen, in: app)
        for tab in tabs {
            if !tab.isEmpty { hittable(tab, in: app)?.tap() }
            sleep(1)
            let name = "P-\(screen)-\(tab)"
            attach(name, app)
            for detail in details[tab] ?? [] {
                guard let row = hittable(detail, in: app) else { XCTFail("No \(detail) on \(name)"); continue }
                row.tap()
                sleep(1)
                attach("\(name)-\(detail)", app)
                app.swipeUp()
                attach("\(name)-\(detail)-below", app)
                app.navigationBars.buttons.firstMatch.tap()
                sleep(1)
            }
            app.swipeUp()
            attach("\(name)-below", app)
            app.swipeDown()
        }
    }

    /// Hidden tabs keep their views, so the first match may not be the one on screen.
    @MainActor
    private func hittable(_ label: String, in app: XCUIApplication, scrolls: Int = 3) -> XCUIElement? {
        let match = NSPredicate(format: "label == %@", label)
        for query in [app.buttons.matching(match), app.staticTexts.matching(match)] {
            // Asking whether something off screen can be tapped fails the test.
            let screen = app.frame
            let shown = query.allElementsBoundByIndex.filter { !$0.frame.isEmpty && screen.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
            if let found = shown.first(where: { $0.isHittable }) { return found }
        }
        // It may be further along in the row of tabs.
        let screen = app.frame
        guard scrolls > 0, let hidden = app.buttons.matching(match).allElementsBoundByIndex.map(\.frame).first(where: { !$0.isEmpty && $0.midX > screen.maxX && $0.maxY < 200 }) else { return nil }
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: screen.maxX - 60, dy: hidden.midY))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -220, dy: 0)))
        sleep(1)
        return hittable(label, in: app, scrolls: scrolls - 1)
    }

    @MainActor
    private func attach(_ name: String, _ app: XCUIApplication) {
        // A turned iPad's app screenshot is cut off.
        let turned = XCUIDevice.shared.orientation.isLandscape
        let shot = XCTAttachment(screenshot: turned ? XCUIScreen.main.screenshot() : app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A row behind the tab bar, or behind the tabs at the top, counts as hittable, but a tap there changes the tab.
    @MainActor
    private func canTap(_ element: XCUIElement, in app: XCUIApplication, below top: CGFloat = 0) -> Bool {
        guard element.exists, element.isHittable else { return false }
        let middle = element.frame.midY, bar = app.tabBars.firstMatch
        // An iPad has its tab bar at the top.
        let bottom = bar.exists && bar.frame.minY > app.frame.midY ? bar.frame.minY : app.frame.maxY
        return middle > top && middle < bottom - 10
    }

    /// Rows below the visible part of a list do not exist until scrolled to.
    @MainActor
    private func scroll(to element: XCUIElement, in app: XCUIApplication) {
        _ = element.waitForExistence(timeout: 5)
        for _ in 0..<4 where !canTap(element, in: app) { app.swipeUp() }
        XCTAssertTrue(element.exists, app.debugDescription)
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
        _ = row.waitForExistence(timeout: 5)
        // Short drags: with large text a full swipe carries the row under the navigation bar.
        let top = app.navigationBars["Browse"].frame.maxY, bottom = app.tabBars.firstMatch.frame.minY
        for _ in 0..<12 where !(row.exists && row.frame.minY >= top && row.frame.maxY <= bottom) {
            let goesBack = row.exists && row.frame.minY < top
            let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: goesBack ? 150 : -150)))
        }
        XCTAssertTrue(row.exists, "No way to reach \(screen)")
        row.tap()
        XCTAssertTrue(app.navigationBars[screen].waitForExistence(timeout: 10), app.debugDescription)
    }
}
