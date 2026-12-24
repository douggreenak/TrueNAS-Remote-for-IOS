import SwiftUI
import XCTest
@testable import TrueNAS_Remote

/// Runs every read through the real decoders using DemoServer's server-shaped JSON.
@MainActor
final class DemoDecodingTests: XCTestCase {
    private let network = TrueNASNetworkManager.shared

    override func setUp() {
        UserDefaults.standard.set(true, forKey: "demoMode")
        UserDefaults.standard.set("normal", forKey: "demoScenario")
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: "demoMode")
        UserDefaults.standard.removeObject(forKey: "demoScenario")
    }

    func testEveryReadDecodes() async throws {
        _ = try await network.fetchSystemInfo()
        var counts: [Int] = []
        counts.append(try await network.fetchAlerts().count)
        counts.append(try await network.fetchBootEnvironments().count)
        counts.append(try await network.fetchPools().count)
        counts.append(try await network.fetchDisks().count)
        counts.append(try await network.fetchDiskTemperatures().count)
        counts.append(try await network.fetchDiskPoolMap().count)
        counts.append(try await network.fetchDatasets().count)
        counts.append(try await network.fetchSnapshots(dataset: "tank/media").count)
        counts.append(try await network.fetchInterfaces().count)
        counts.append(try await network.fetchSMBShares().count)
        counts.append(try await network.fetchNFSShares().count)
        counts.append(try await network.fetchISCSITargets().count)
        counts.append(try await network.fetchISCSIExtents().count)
        counts.append(try await network.fetchSnapshotTasks().count)
        counts.append(try await network.fetchReplicationTasks().count)
        counts.append(try await network.fetchCloudSyncTasks().count)
        counts.append(try await network.fetchRsyncTasks().count)
        counts.append(try await network.fetchScrubTasks().count)
        counts.append(try await network.fetchServices().count)
        counts.append(try await network.fetchVMs().count)
        counts.append(try await network.fetchContainers().count)
        counts.append(try await network.fetchApps().count)
        counts.append(try await network.fetchUsers().count)
        counts.append(try await network.fetchGroups().count)
        counts.append(try await network.fetchCertificates().count)
        counts.append(try await network.fetchReporting(graph: .cpu).count)
        XCTAssertFalse(counts.contains(0), "A decoder returned nothing: \(counts)")
        _ = try await network.fetchNetworkConfig()
    }

    @MainActor
    func testAlertServiceIsCompleteOnlyWithWhatItNeeds() throws {
        let telegram = try XCTUnwrap(AlertServiceKind.of("Telegram"))
        var attributes = Draft(telegram.blank)
        XCTAssertFalse(telegram.isComplete(attributes))
        attributes["bot_token"] = .string("x")
        attributes["chat_ids"] = .array([.int(-5)])
        XCTAssertTrue(telegram.isComplete(attributes))
        XCTAssertTrue(AlertServiceKind.all[0].isComplete(Draft(AlertServiceKind.all[0].blank)), "Email needs no address")
        XCTAssertEqual(AlertServiceKind.of("SNMPTrap")?.blank["community"], .null)
    }

    @MainActor
    func testAuditFilterIsAppliedByTheServer() throws {
        var filter = AuditFilter()
        filter.user = "al"; filter.failuresOnly = true; filter.days = 1
        let query = filter.query(offset: 100, now: Date(timeIntervalSince1970: 100_000))
        let filters = try XCTUnwrap(query["query-filters"] as? [[Any]])
        XCTAssertEqual(filters.map { $0[0] as? String }, ["username", "success", "message_timestamp"])
        XCTAssertEqual(filters.last?.last as? Int, 13_600)
        XCTAssertEqual((query["query-options"] as? [String: Any])?["offset"] as? Int, 100)
        XCTAssertNil((filter.export(as: "CSV")["query-options"] as? [String: Any])?["limit"], "An export holds everything")
    }

    @MainActor
    func testACMEOrderNeedsAProviderForEveryName() {
        let request = Draft(["id": .int(2), "common": .string("a.test"), "san": .array([.string("a.test"), .string("b.test")])])
        let kind = CertificateKind.acme(request)
        var draft = kind.blank
        draft["name"] = .string("x"); draft["tos"] = .bool(true); draft["dns_mapping"] = .object(["a.test": .int(1)])
        XCTAssertFalse(kind.isComplete(draft))
        draft["dns_mapping"] = .object(["a.test": .int(1), "b.test": .int(1)])
        XCTAssertTrue(kind.isComplete(draft))
        XCTAssertEqual(kind.prepared(draft)["csr_id"].int, 2)
        var elliptic = CertificateKind.request.blank
        elliptic["key_type"] = .string("EC")
        XCTAssertEqual(CertificateKind.request.prepared(elliptic)["key_length"], .null)
    }

    func testGraphTitlesDropThePlaceholder() {
        XCTAssertEqual(GraphInfo(name: "disk", title: "Disk I/O ({identifier})", verticalLabel: "", identifiers: nil).shortTitle, "Disk I/O")
        XCTAssertEqual(GraphInfo.short("sda | Type: HDD"), "sda")
    }

    private func screen(_ text: String, columns: Int = 10, rows: Int = 3) -> Terminal {
        var terminal = Terminal(columns: columns, rows: rows)
        terminal.feed(Data(text.utf8))
        return terminal
    }

    func testTerminalWrapsScrollsAndRemembers() {
        let terminal = screen("one\r\ntwo\r\nthree\r\nabcdefghijkl")
        XCTAssertEqual(terminal.screen.map { String($0.map(\.character)) }, ["three     ", "abcdefghij", "kl        "])
        XCTAssertEqual(terminal.history.count, 2)
        XCTAssertEqual(terminal.cursor.column, 2)
        XCTAssertEqual(terminal.text, "one\ntwo\nthree\nabcdefghij\nkl")
    }

    func testTerminalMovesErasesAndColors() {
        var terminal = screen("hello\u{1B}[1;2Hxy\u{1B}[K\u{1B}[3;1H\u{1B}[1;38;5;196;44mZ\u{1B}[0m")
        XCTAssertEqual(terminal.text, "hxy\n\nZ")
        XCTAssertEqual(terminal.screen[2][0].style, .init(foreground: .index(196), background: .index(4), isBold: true))
        terminal.feed(Data("\u{1B}[6n".utf8))
        XCTAssertEqual(terminal.takeReplies(), Data("\u{1B}[3;2R".utf8))
        XCTAssertTrue(terminal.takeReplies().isEmpty)
        XCTAssertEqual(TerminalPalette.value(.index(196)), 0xFF0000)
    }

    func testTerminalKeepsTheShellBehindAnEditor() {
        var terminal = screen("shell\u{1B}[?1049h\u{1B}[Heditor\u{1B}[2;3r\u{1B}[3;1Ha\nb")
        XCTAssertEqual(terminal.screen[0].first?.character, "e", "Scrolling part of the screen leaves the rest")
        XCTAssertTrue(terminal.history.isEmpty)
        terminal.feed(Data("\u{1B}[?1049l".utf8))
        XCTAssertEqual(terminal.text, "shell")
        XCTAssertEqual(terminal.cursor.column, 5)
    }

    func testTerminalTakesSplitAndBrokenText() {
        var terminal = Terminal(columns: 10, rows: 2)
        for byte in Data("é─\u{1B}]0;title\u{7}\u{1B}(0q\u{1B}(Bq".utf8) { terminal.feed(Data([byte])) }
        XCTAssertEqual(terminal.text, "é──q")
        terminal.feed(Data([0xE2, 0x94, 0x41]))
        XCTAssertEqual(terminal.text, "é──q\u{FFFD}A")
    }

    func testTerminalSurvivesAnything() {
        var generator = SystemRandomNumberGenerator()
        let letters = Array("\u{1B}[?;0123456789ABCDHJKLMPSTXrmhl@\r\n\t\u{8}xé".utf8)
        for _ in 0..<200 {
            var terminal = Terminal(columns: 7, rows: 4)
            for _ in 0..<10 {
                terminal.feed(Data((0..<60).map { _ in letters.randomElement(using: &generator)! }))
                terminal.resize(columns: .random(in: 1...12), rows: .random(in: 1...8))
                XCTAssertEqual(terminal.screen.count, terminal.rows)
                XCTAssertTrue(terminal.screen.allSatisfy { $0.count == terminal.columns })
            }
        }
    }

    func testTerminalKeys() {
        XCTAssertEqual(TerminalKey.control("c"), Data([3]))
        XCTAssertNil(TerminalKey.control("1"))
        XCTAssertEqual(TerminalKey.up.bytes(application: true), Data("\u{1B}OA".utf8))
    }

    func testLargeUploadIsWrittenLikeASmallOne() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "a \"b\".txt")
        try Data("content".utf8).write(to: file)
        let body = try await TrueNASNetworkManager.multipartFile(Data("{}".utf8), file: file, boundary: "x")
        XCTAssertEqual(try Data(contentsOf: body), TrueNASNetworkManager.multipart(Data("{}".utf8), file: Data("content".utf8), filename: file.lastPathComponent, boundary: "x"))
        try FileManager.default.removeItem(at: body)
        try FileManager.default.removeItem(at: file)
    }

    @MainActor
    func testFileNamesAndPermissions() throws {
        XCTAssertFalse(FilesView.isName("a/b"))
        XCTAssertFalse(FilesView.isName(".."))
        XCTAssertTrue(FilesView.isName("New folder"))
        let file = try JSONDecoder().decode(ServerFile.self, from: Data(#"{"name": "a", "type": "FILE", "mode": 33188}"#.utf8))
        XCTAssertEqual(file.permissions, "rw-r--r--")
    }

    func testUploadPutsTheDescriptionFirst() throws {
        let body = TrueNASNetworkManager.multipart(Data(#"{"method":"config.upload"}"#.utf8), file: Data("DB".utf8), filename: "my\"\r\nX: file.db", boundary: "B")
        XCTAssertEqual(String(data: body, encoding: .utf8),
                       "--B\r\nContent-Disposition: form-data; name=\"data\"\r\n\r\n{\"method\":\"config.upload\"}\r\n--B\r\nContent-Disposition: form-data; name=\"file\"; filename=\"myX: file.db\"\r\nContent-Type: application/octet-stream\r\n\r\nDB\r\n--B--\r\n")
    }

    func testBootEnvironmentsTellRunningFromNext() async throws {
        let found = try await network.fetchBootEnvironments()
        XCTAssertEqual(found.map(\.isRunning), [true, false])
        XCTAssertEqual(found.map(\.isNext), [true, false])
    }

    func testScheduleSummaries() {
        XCTAssertEqual(CronSchedule(minute: "30", hour: "3").summary, "Daily at 3:30 AM")
        XCTAssertEqual(CronSchedule(minute: "0", hour: "0", dom: "1", month: "1").summary, "Cron: 0 0 1 1 *")
    }

    @MainActor
    func testJobAnswersAreFollowed() async throws {
        DemoServer.jobDuration = 0
        defer { DemoServer.jobDuration = nil; DemoServer.jobError = nil }
        try await network.sendFollowing("tunable.create", [["var": "a", "value": "1"]], title: "Save tunable")
        DemoServer.jobError = "Sysctl does not exist"
        do {
            try await network.sendFollowing("tunable.create", [["var": "a", "value": "1"]], title: "Save tunable")
            XCTFail("A failed job must throw")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Sysctl"), error.localizedDescription) }
    }

    @MainActor
    func testInterfacePayloads() {
        var bridge = InterfaceForm.blank
        bridge["bridge_members"] = .array([.string("enp2s0")])
        let new = InterfaceForm.payload(bridge, addresses: ["192.0.2.20/24", "2001:db8::1/64"], from: nil)
        XCTAssertEqual(new.text("type"), "BRIDGE")
        XCTAssertFalse(new.has("name"), "The server picks the name")
        XCTAssertFalse(new.has("vlan_tag"))
        XCTAssertFalse(new.has("lag_protocol"))
        XCTAssertEqual(new["aliases"].array?.count, 2)

        let old = Draft(["id": .string("enp1s0"), "name": .string("enp1s0"), "type": .string("PHYSICAL"), "ipv4_dhcp": .bool(true),
                         "aliases": .array([]), "state": .object([:])])
        XCTAssertTrue(InterfaceForm.payload(old, addresses: [], from: old).isEmpty)
        var edited = old
        edited["ipv4_dhcp"] = .bool(false)
        XCTAssertEqual(InterfaceForm.payload(edited, addresses: ["192.0.2.20/24"], from: old).values.keys.sorted(), ["aliases", "ipv4_dhcp"])

        for wrong in ["192.0.2.20", "192.0.2.20/33", "192.0.2/24", "192.0.2.300/24", "x/24", "/24"] { XCTAssertNil(InterfaceForm.alias(wrong), wrong) }
    }

    @MainActor
    func testInterfaceChangesAreTestedThenKept() async throws {
        let changes = InterfaceChanges()
        await changes.refresh()
        XCTAssertEqual(changes.stage, .none)
        try await network.send("interface.update", ["enp1s0", ["mtu": 9000]])
        await changes.refresh()
        XCTAssertEqual(changes.stage, .waiting)
        await changes.test()
        XCTAssertEqual(changes.losses?.fields, ["ipv4gateway", "nameserver1"], "Asks before it drops the gateway")
        XCTAssertEqual(changes.stage, .waiting)
        try await changes.commit()
        guard case .testing(let until) = changes.stage else { return XCTFail("Not testing") }
        XCTAssertEqual(until.timeIntervalSinceNow, 60, accuracy: 5)
        let sent = DemoServer.sentParams["interface.commit"] ?? ""
        XCTAssertTrue(sent.contains("\"rollback\":true"), sent)
        await changes.keep()
        XCTAssertEqual(changes.stage, .none)
    }

    func testSnakeCaseFieldsAreDecoded() async throws {
        let tasks = try await network.fetchSnapshotTasks()
        XCTAssertEqual(tasks.first?.lifetime, "30 days")
        let replication = try await network.fetchReplicationTasks()
        XCTAssertEqual(replication.first?.sourcePath, "tank/media")
        let datasets = try await network.fetchDatasets()
        XCTAssertEqual(datasets.first?.snapshotCount, 3)
    }

    func testServiceControlUsesServiceControl() async throws {
        _ = try await network.controlService(name: "cifs", action: "restart")
        XCTAssertEqual(try sent("service.control") as NSArray,
                       ["RESTART", "cifs", ["silent": false]] as NSArray)
    }

    func testBootEnvironmentActivateSendsAnObject() async throws {
        try await network.activateBootEnvironment(id: "25.10.3")
        XCTAssertEqual(try sent("boot.environment.activate") as NSArray, [["id": "25.10.3"]] as NSArray)
    }

    func testDatasetsAreRequestedAsATree() async throws {
        let datasets = try await network.fetchDatasets()
        let options = try XCTUnwrap(try sent("pool.dataset.query").last as? [String: [String: Bool]])
        XCTAssertEqual(options["extra"]?["flat"], false)
        XCTAssertEqual(datasets.first?.comments, "Demo dataset")
    }

    func testValuesThatDifferOn27() async throws {
        let temperatures = try await network.fetchDiskTemperatures()
        XCTAssertEqual(temperatures.count, 6)    // the disk reporting null is left out
        let config = try await network.fetchNetworkConfig()
        XCTAssertEqual(config.ipv4Gateway, "192.0.2.1")
        XCTAssertEqual(config.nameservers, ["192.0.2.1", "192.0.2.2"])
        let smb = try await network.fetchSMBShares()
        XCTAssertEqual(smb.first?.readOnly, true)
        let snapshots = try await network.fetchSnapshots(dataset: "tank/media")
        XCTAssertEqual(snapshots.first?.holdCount, 1)
        let apps = try await network.fetchApps()
        XCTAssertEqual(apps.last?.status, .error)
        let users = try await network.fetchUsers()
        XCTAssertEqual(users.map(\.sudoEnabled), [false, false, true])
        let scrubs = try await network.fetchScrubTasks()
        XCTAssertEqual(scrubs.first?.schedule, "Sun at 12:00 AM")
    }

    func testStatusNames() {
        XCTAssertEqual(TaskRunStatus(server: "FINISHED"), .success)
        XCTAssertEqual(TaskRunStatus(server: "ERROR"), .failed)
        XCTAssertEqual(AlertLevel(server: "EMERGENCY"), .critical)
    }

    func testSchedules() {
        func text(_ h: String, _ m: String, dow: String = "*", dom: String = "*") -> String {
            network.scheduleString(h, m, dow: dow, dom: dom)
        }
        XCTAssertEqual(text("2", "0"), "Daily at 2:00 AM")
        XCTAssertEqual(text("13", "5", dow: "1,3"), "Mon/Wed at 1:05 PM")
        XCTAssertEqual(text("0", "0", dow: "sun"), "Sun at 12:00 AM")
        XCTAssertEqual(text("3", "0", dom: "11"), "Monthly on the 11th at 3:00 AM")
        XCTAssertEqual(text("*/2", "0"), "Cron: 0 */2 * * *")
    }

    func testJobFollowsToSuccess() async throws {
        DemoServer.jobDuration = 0.05
        defer { DemoServer.jobDuration = nil }
        let job = try await network.runReplicationTask(id: 1)
        try await JobCenter.shared.follow(job, title: "Replication", every: .milliseconds(20))
        XCTAssertTrue(JobCenter.shared.jobs.isEmpty)
    }

    func testFailedJobThrowsTheServerReason() async throws {
        DemoServer.jobDuration = 0
        DemoServer.jobError = "Remote host is unreachable"
        defer { DemoServer.jobDuration = nil; DemoServer.jobError = nil }
        let job = try await network.runRsyncTask(id: 1)
        do {
            try await JobCenter.shared.follow(job, title: "Rsync", every: .milliseconds(20))
            XCTFail("Expected the job to fail")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Remote host is unreachable"))
        }
    }

    func testRunningJobCanBeAborted() async throws {
        let job = try await network.runCloudSyncTask(id: 1)
        let follow = Task { try await JobCenter.shared.follow(job, title: "Sync", every: .milliseconds(20)) }
        while JobCenter.shared.jobs.first?.abortable != true { try await Task.sleep(for: .milliseconds(10)) }
        try await JobCenter.shared.abort(JobCenter.shared.jobs[0])
        do {
            try await follow.value
            XCTFail("Expected the job to end as aborted")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("aborted"))
        }
    }

    func testOfflineStateIsReportedAndCleared() async throws {
        UserDefaults.standard.set("offline", forKey: "demoScenario")
        _ = try? await network.fetchPools()
        XCTAssertEqual(ConnectionMonitor.shared.offlineReason, "The demo server is switched off")
        UserDefaults.standard.set("normal", forKey: "demoScenario")
        await ConnectionMonitor.shared.retry()
        XCTAssertNil(ConnectionMonitor.shared.offlineReason)
    }

    func testOnlyReadsAreSentAgain() {
        for method in ["pool.query", "system.info", "reporting.get_data", "core.get_jobs"] {
            XCTAssertTrue(TrueNASNetworkManager.isSafeToRepeat(method), method)
        }
        for method in ["pool.snapshot.create", "pool.snapshot.rollback", "service.control",
                       "app.redeploy", "vm.stop", "replication.run", "boot.environment.activate"] {
            XCTAssertFalse(TrueNASNetworkManager.isSafeToRepeat(method), method)
        }
    }

    func testCertificateDecisions() {
        func decide(_ system: Bool, _ pinned: String?) -> CertificateTrust.Decision {
            CertificateTrust.decide(systemTrusts: system, fingerprint: "AA", pinned: pinned)
        }
        XCTAssertEqual(decide(true, nil), .accept)
        XCTAssertEqual(decide(true, "BB"), .accept)
        XCTAssertEqual(decide(false, "AA"), .accept)
        XCTAssertEqual(decide(false, nil), .untrusted)
        XCTAssertEqual(decide(false, "BB"), .changed)
    }

    func testApprovedCertificateIsRemembered() {
        let server = "Test-Host:443"
        defer { CertificateTrust.forget(server) }
        CertificateTrust.trust(.init(server: server, fingerprint: "AA:BB", changed: false))
        XCTAssertEqual(CertificateTrust.pin(for: "test-host:443"), "AA:BB")
    }

    func testOneFailedPartDoesNotHideTheOthers() async {
        var failures = LoadFailures()
        let good = await attempt { @MainActor in 1 }
        let bad = await attempt { @MainActor () throws -> Int in throw NetworkError.rpcError(1, "no permission") }
        XCTAssertEqual(failures.value("apps", good), 1)
        XCTAssertNil(failures.value("services", bad))
        XCTAssertEqual(failures.items.map(\.section), ["services"])
        XCTAssertEqual(failures.value("services", good), 1)
        XCTAssertTrue(failures.items.isEmpty)
    }

    func testListsTellFailedFromEmpty() async {
        func phase(_ failures: LoadFailures, isEmpty: Bool = true) -> ListPhase {
            ListPhase(isEmpty: isEmpty, failures: failures, sections: ["targets", "extents"])
        }
        let none = await attempt { @MainActor in 0 }
        let bad = await attempt { @MainActor () throws -> Int in throw NetworkError.rpcError(1, "no permission") }
        let cancelled = await attempt { @MainActor () throws -> Int in throw CancellationError() }

        var failures = LoadFailures()
        XCTAssertEqual(phase(failures), .loading)
        _ = failures.value("targets", none)
        XCTAssertEqual(phase(failures), .loading)
        _ = failures.value("extents", cancelled)
        XCTAssertEqual(phase(failures), .loading)
        XCTAssertFalse(failures.isComplete)    // so that the next visit loads it
        _ = failures.value("extents", bad)
        guard case .failed(let section, _) = phase(failures) else { return XCTFail("Expected a failure") }
        XCTAssertEqual(section, "extents")
        XCTAssertEqual(phase(failures, isEmpty: false), .content)
        _ = failures.value("extents", none)
        XCTAssertEqual(phase(failures), .empty)
        XCTAssertTrue(failures.isComplete)
    }

    func testListsAreSearchedAndSorted() async throws {
        let disks = try await network.fetchDisks()
        func names(_ query: String, _ sort: SortOption<Disk>) -> [String] {
            ItemList<Disk, EmptyView>.arrange(disks, query: query, searchText: { [$0.id, $0.serial] }, sort: sort).map(\.id)
        }
        XCTAssertEqual(names(" demo-sdb ", .text("Name") { $0.id }), ["sdb"])
        XCTAssertEqual(names("", .text("Name") { $0.id }).count, disks.count)
        XCTAssertEqual(names("", .largest("Last") { $0.id }).first, "sdj")
        XCTAssertTrue(names("nothing", .text("Name") { $0.id }).isEmpty)

        let numbered = SortOption<String>.text("Name") { $0 }
        XCTAssertEqual(["disk10", "disk2"].sorted(by: numbered.precedes), ["disk2", "disk10"])
        let dated = SortOption<Date?>.newest("Last Run") { $0 }
        XCTAssertEqual([nil, Date(timeIntervalSince1970: 1)].sorted(by: dated.precedes).last, .some(nil))
    }

    private func signIn(_ username: String, _ password: String, token: String? = nil,
                        code: String? = nil) async throws -> SignIn.Outcome {
        try await SignIn.run(.password(username: username, password: password), token: token, code: code) {
            try DemoServer.respond(method: $0, params: $1)
        }
    }

    func testPasswordSignIn() async throws {
        var outcome = try await signIn("alex", "secret")
        XCTAssertEqual(outcome, .signedIn(token: "demo-token"))
        let sentLogin = try XCTUnwrap(sent("auth.login_ex").first as? [String: Any])
        XCTAssertEqual(sentLogin["mechanism"] as? String, "PASSWORD_PLAIN")

        outcome = try await signIn("otp", "secret")
        XCTAssertEqual(outcome, .needsCode(username: "otp"))
        outcome = try await signIn("otp", "secret", code: "000000")
        XCTAssertEqual(outcome, .needsCode(username: "otp"))
        outcome = try await signIn("otp", "secret", code: "123456")
        XCTAssertEqual(outcome, .signedIn(token: "demo-token"))
        // A token spares the code; one that has expired falls back to asking.
        outcome = try await signIn("otp", "secret", token: "demo-token")
        XCTAssertEqual(outcome, .signedIn(token: "demo-token"))
        outcome = try await signIn("otp", "secret", token: "expired")
        XCTAssertEqual(outcome, .needsCode(username: "otp"))
    }

    func testRefusedSignInIsNotRepeated() async {
        do {
            _ = try await signIn("alex", "wrong")
            XCTFail("Expected a refusal")
        } catch {
            XCTAssertNotNil(TrueNASNetworkManager.refusal(from: error))
        }
        XCTAssertNil(TrueNASNetworkManager.refusal(from: NetworkError.connectionFailed("offline")))
    }

    func testAPIKeySignIn() async throws {
        let good = try await SignIn.run(.apiKey("1-abc"), token: nil, code: nil) {
            try DemoServer.respond(method: $0, params: $1)
        }
        XCTAssertEqual(good, .signedIn(token: nil))
        do {
            _ = try await SignIn.run(.apiKey("wrong"), token: nil, code: nil) {
                try DemoServer.respond(method: $0, params: $1)
            }
            XCTFail("Expected a refusal")
        } catch {}
    }

    /// Replies that are a bare value have to stay valid JSON.
    func testPlainRepliesAreReadable() throws {
        func result<T: Decodable>(_ json: String, as type: T.Type) throws -> T {
            let parsed = TrueNASNetworkManager._parseMessage(.string("{\"id\":\"1\",\"result\":\(json)}"))
            guard case .result(let data) = parsed.outcome else { throw NetworkError.decodingError("no result") }
            return try JSONDecoder().decode(T.self, from: data)
        }
        XCTAssertEqual(try result("\"27.0.1\"", as: String.self), "27.0.1")
        XCTAssertEqual(try result("true", as: Bool.self), true)
        XCTAssertEqual(try result("42", as: Int.self), 42)
        XCTAssertNil(try result("null", as: Int?.self))
    }

    func testProfilesFromEarlierVersionsStillLoad() throws {
        let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"NAS","hostURL":"https://nas","apiKey":""}]"#
        let profiles = try JSONDecoder().decode([SettingsViewModel.ServerProfile].self, from: Data(old.utf8))
        XCTAssertEqual(profiles.first?.name, "NAS")
        XCTAssertEqual(profiles.first?.usesPassword, false)
    }

    func testKeychainValuesCanBeReplaced() {
        let key = "test.\(UUID().uuidString)"
        defer { KeychainManager.delete(key: key) }
        XCTAssertTrue(KeychainManager.save("first", for: key))
        XCTAssertTrue(KeychainManager.save("second", for: key))
        XCTAssertEqual(KeychainManager.load(key: key), "second")
    }

    func testDatasetFailureIsNotShownAsEmpty() async {
        UserDefaults.standard.set("error", forKey: "demoScenario")
        let storage = StorageViewModel()
        await storage.refreshDatasets()
        XCTAssertEqual(storage.failures.items.map(\.section), ["datasets"])
        XCTAssertNil(storage.errorMessage)
    }

    func testFailuresReachTheScreens() async {
        UserDefaults.standard.set("error", forKey: "demoScenario")
        let shares = SharesViewModel()
        await shares.refresh()
        XCTAssertEqual(shares.failures.items.count, 15)
        let system = SystemViewModel()
        await system.refresh()
        XCTAssertEqual(system.failures.items.count, 4)
    }

    func testIrreversibleActionsNeedTheExactName() {
        let action = PendingAction(title: "Delete", target: "auto-1", requiresName: true,
                                   effects: [], button: "Delete") {}
        XCTAssertFalse(action.isConfirmed(by: ""))
        XCTAssertFalse(action.isConfirmed(by: "auto-2"))
        XCTAssertTrue(action.isConfirmed(by: "auto-1 "))
    }

    func testRolesDecideWhatIsOffered() async {
        let access = AccountAccess.shared
        defer { access.reset() }
        access.reset()
        XCTAssertTrue(access.allows("vm.start"), "unknown roles must not block anything")

        UserDefaults.standard.set("readonly", forKey: "demoScenario")
        await access.refresh()
        XCTAssertEqual(access.username, "viewer")
        XCTAssertFalse(access.allows("vm.start"))
        XCTAssertFalse(access.allows("pool.snapshot.delete"))

        UserDefaults.standard.removeObject(forKey: "demoScenario")
        await access.refresh()
        XCTAssertTrue(access.allows("pool.snapshot.delete"))
    }

    func testSharingRolesControlOnlyTheirService() {
        let smb = AccountAccess.rolesPermitting("service.control", service: "cifs")
        XCTAssertEqual(smb, ["SERVICE_WRITE", "SHARING_SMB_WRITE"])
        XCTAssertEqual(AccountAccess.rolesPermitting("service.control", service: "ssh"), ["SERVICE_WRITE"])
    }

    func testEventsMarkWhatChanged() {
        let events = ServerEvents.shared
        let before = events.revision(of: ["app.query"])
        events.receive(Data(#"{"msg":"changed","collection":"app.query","id":"jellyfin"}"#.utf8))
        events.receive(Data(#"{"nonsense":true}"#.utf8))
        XCTAssertEqual(events.revision(of: ["app.query"]), before + 1)
    }

    func testOldVersionsAreRecognised() async {
        for version in ["25.10.0", "25.10.9", "27.0.1", "26.04", "", "master"] {
            XCTAssertTrue(AccountAccess.isSupported(version: version), version)
        }
        XCTAssertFalse(AccountAccess.isSupported(version: "25.04.2"))
        XCTAssertFalse(AccountAccess.isSupported(version: "24.10"))

        defer { AccountAccess.shared.reset() }
        UserDefaults.standard.set("old", forKey: "demoScenario")
        await AccountAccess.shared.refresh()
        XCTAssertEqual(AccountAccess.shared.version, "24.10.2")
    }

    func testValidationErrorsAreReadPerField() {
        let error: [String: Any] = ["code": -32602, "data": ["extra": [
            ["pool_snapshot_create.name", "Name is taken", 17],
            ["pool_snapshot_create.dataset", "Dataset is locked", 22]]]]
        let fields = FieldError.list(from: error)
        XCTAssertEqual(fields.map(\.field), ["name", "dataset"])
        XCTAssertTrue(FieldError.list(from: ["code": -32001]).isEmpty)

        let shown = FormErrors(NetworkError.invalid(fields), shownFields: ["name"])
        XCTAssertEqual(shown.messages(for: "name"), ["Name is taken"])
        XCTAssertEqual(shown.general, ["dataset: Dataset is locked"])
    }

    private func sent(_ method: String) throws -> [Any] {
        let text = try XCTUnwrap(DemoServer.sentParams[method], "\(method) was not called")
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any])
    }

    func testErrorScenarioThrows() async {
        UserDefaults.standard.set("error", forKey: "demoScenario")
        do {
            _ = try await network.fetchPools()
            XCTFail("Expected an error")
        } catch {}
    }

    func testServerJobsFollowEvents() async throws {
        let center = JobCenter.shared
        await center.refresh()
        let failed = try XCTUnwrap(center.serverJobs.first { $0.id == 51 })
        XCTAssertEqual(failed.error, "Access denied by the provider")
        XCTAssertNotNil(failed.timeFinished?.date)
        XCTAssertEqual(center.serverJobs.first { $0.id == 50 }?.title, "Pool scrub")

        func event(_ id: Int, _ state: String, transient: Bool = false) -> Data {
            Data("""
            {"msg":"changed","collection":"core.get_jobs","id":\(id),"fields":{"id":\(id),"method":"app.update",
             "description":null,"state":"\(state)","transient":\(transient),"progress":{"percent":5,"description":null}}}
            """.utf8)
        }
        let before = center.runningCount
        center.apply(event: event(900, "RUNNING"))
        XCTAssertEqual(center.serverJobs.first?.id, 900)
        XCTAssertEqual(center.runningCount, before + 1)
        center.apply(event: event(900, "SUCCESS"))
        XCTAssertEqual(center.runningCount, before)
        center.apply(event: event(901, "RUNNING", transient: true))
        XCTAssertEqual(center.runningCount, before)
    }

    func testAlertCanBeDismissedAndRestored() async throws {
        let system = SystemViewModel()
        await system.refreshAlerts()
        let alert = try XCTUnwrap(system.activeAlerts.first)
        try await system.setDismissed(true, alert)
        await system.refreshAlerts()
        XCTAssertFalse(system.activeAlerts.contains { $0.id == alert.id })
        try await system.setDismissed(false, alert)
        await system.refreshAlerts()
        XCTAssertTrue(system.activeAlerts.contains { $0.id == alert.id })
    }

    func testSearchFindsEverySection() {
        XCTAssertEqual(Set(SearchEntry.all.map(\.section)), Set(AppSection.allCases))
        XCTAssertEqual(Set(SearchEntry.all.map(\.id)).count, SearchEntry.all.count)
        XCTAssertEqual(SearchEntry.matching("samba").map(\.title), ["SMB Shares"])
        XCTAssertEqual(SearchEntry.matching("snap").first?.title, "Snapshot Tasks")
        XCTAssertEqual(SearchEntry.matching("cloud backup").map(\.title), ["TrueCloud Backup", "Cloud Sync"])
        XCTAssertTrue(SearchEntry.matching("  ").isEmpty)
        XCTAssertTrue(SearchEntry.matching("zzz").isEmpty)
    }

    func testHealthSummary() async throws {
        let pools = try await TrueNASNetworkManager.shared.fetchPools()
        let alerts = try await TrueNASNetworkManager.shared.fetchAlerts()
        let bad = HealthSummary(pools: pools, alerts: alerts)
        XCTAssertEqual(bad.level, .critical)
        XCTAssertTrue(bad.issues.contains { $0.text == "backup-pool is degraded" }, "\(bad.issues)")
        XCTAssertEqual(HealthSummary(pools: pools.filter { $0.status.isHealthy }, alerts: []).level, .healthy)
        // Not knowing must not look like good news.
        XCTAssertEqual(HealthSummary(pools: nil, alerts: []).level, .unknown)
        XCTAssertEqual(HealthSummary(pools: [], alerts: nil).level, .unknown)
    }

    func testDashboardOrderKeepsNewCards() {
        XCTAssertEqual(DashboardCard.order(saved: []), DashboardCard.allCases)
        let order = DashboardCard.order(saved: ["network", "gone", "alerts", "network"])
        XCTAssertEqual(Array(order.prefix(2)), [.network, .alerts])
        XCTAssertEqual(Set(order), Set(DashboardCard.allCases))
        XCTAssertEqual(order.count, DashboardCard.allCases.count)
    }

    func testLiveFiguresReachTheDashboard() throws {
        ServerEvents.shared.receive(DemoServer.liveEvent())
        let dashboard = DashboardViewModel()
        dashboard.apply(try XCTUnwrap(ServerEvents.shared.live))
        XCTAssertEqual(dashboard.systemInfo.cpuUsage, 23.5)
        XCTAssertEqual(dashboard.systemInfo.memoryUsed, 40 * 1_073_741_824)
        XCTAssertEqual(dashboard.received, 5_250_000)
        XCTAssertEqual(dashboard.liveTemperature, 48)
    }

    func testUpdateCheck() async {
        let dashboard = DashboardViewModel()
        await dashboard.checkForUpdate()
        XCTAssertEqual(dashboard.availableUpdate, "27.0.1")
    }

    func testRollbackDestroysNewerSnapshotsOnlyWhenThereAreSome() async throws {
        let storage = StorageViewModel()
        await storage.refreshSnapshots(dataset: "tank/media")
        XCTAssertEqual(storage.snapshots.map(\.name), ["auto-1", "auto-2", "auto-3"])   // newest first
        let oldest = try XCTUnwrap(storage.snapshots.last)
        XCTAssertEqual(storage.snapshots(newerThan: oldest).map(\.name), ["auto-1", "auto-2"])
        XCTAssertTrue(storage.snapshots(newerThan: storage.snapshots[0]).isEmpty)

        await storage.rollbackSnapshot(oldest, destroyingNewer: true)
        let args = try sent("pool.snapshot.rollback")
        XCTAssertEqual(args[0] as? String, "tank/media@auto-3")
        XCTAssertEqual(args[1] as? [String: Bool], ["recursive": true])
        try await storage.renameSnapshot(oldest, to: "kept")
        XCTAssertEqual((try sent("pool.snapshot.rename")[1] as? [String: Any])?["new_name"] as? String, "tank/media@kept")
    }

    func testDatasetEditSendsOnlyChanges() async throws {
        let storage = StorageViewModel()
        await storage.refreshDatasets()
        let media = try XCTUnwrap(storage.dataset(id: "tank/media"))
        let original = DatasetDraft(media)
        XCTAssertEqual(original.compression, "INHERIT")
        XCTAssertEqual(original.atime, "OFF")
        XCTAssertEqual(original.recordsize, "1M")
        XCTAssertNil(original.quota)
        XCTAssertTrue(original.changes(from: original).isEmpty)

        var edited = original
        edited.refquota = nil
        edited.compression = "ZSTD"
        try await storage.updateDataset("tank/media", edited.changes(from: original))
        let data = try XCTUnwrap(try sent("pool.dataset.update")[1] as? [String: Any])
        XCTAssertEqual(Set(data.keys), ["refquota", "compression"])
        XCTAssertEqual(data["refquota"] as? Int, 0)
    }

    func testDatasetCreation() {
        var draft = DatasetDraft()
        draft.name = " films "
        draft.shareType = "SMB"
        let data = draft.creation(parent: "tank/media")
        XCTAssertEqual(data["name"] as? String, "tank/media/films")
        XCTAssertEqual(data["share_type"] as? String, "SMB")
        XCTAssertNil(data["quota"])
        draft.isVolume = true
        draft.volsize = 10 * 1_073_741_824
        let volume = draft.creation(parent: "tank")
        XCTAssertEqual(volume["type"] as? String, "VOLUME")
        XCTAssertEqual(volume["volsize"] as? Int64, 10 * 1_073_741_824)
        XCTAssertNil(volume["share_type"])
    }

    func testDeletingADatasetNamesWhatGoesWithIt() async throws {
        let storage = StorageViewModel()
        await storage.refreshDatasets()
        let media = try XCTUnwrap(storage.dataset(id: "tank/media"))
        let effects = await storage.deletionEffects(of: media).joined(separator: "\n")
        XCTAssertTrue(effects.contains("a-very-long-dataset-name"), effects)
        XCTAssertTrue(effects.contains("6 snapshots are destroyed"), effects)
        XCTAssertTrue(effects.contains("SMB Share: media"), effects)
        let deleted = await storage.deleteDataset(media)
        XCTAssertTrue(deleted)
        XCTAssertEqual(try sent("pool.dataset.delete")[1] as? [String: Bool], ["recursive": true])
    }

    func testQuotas() async throws {
        let quotas = try await TrueNASNetworkManager.shared.fetchQuotas(dataset: "tank/media", kind: .user)
        XCTAssertEqual(quotas.map(\.title), ["root", "alex", "ID 3071"])
        try await TrueNASNetworkManager.shared.setQuota(dataset: "tank/media", kind: .group, account: "family", bytes: 0, objects: 5)
        let list = try XCTUnwrap(try sent("pool.dataset.set_quota")[1] as? [[String: Any]])
        XCTAssertEqual(list.map { $0["quota_type"] as? String }, ["GROUP", "GROUPOBJ"])
        XCTAssertEqual(list.map { $0["quota_value"] as? Int }, [0, 5])
    }

    func testLockingAndUnlocking() async throws {
        DemoServer.jobDuration = 0
        defer { DemoServer.jobDuration = nil }
        let storage = StorageViewModel()
        await storage.refreshDatasets()
        func hidden() throws -> Dataset { try XCTUnwrap(storage.dataset(id: "tank/private")) }
        XCTAssertTrue(try hidden().usesPassphrase)
        XCTAssertTrue(try hidden().isEncryptionRoot)
        let effects = await storage.lockEffects(of: try hidden())
        XCTAssertTrue(effects.contains("SMB Share: media"))

        await storage.lock(try hidden())
        XCTAssertTrue(try hidden().encryption.isLocked)

        // The job succeeds, so only its result tells that the passphrase was wrong.
        do {
            try await storage.unlock(try hidden(), with: .passphrase("wrong"), recursive: true, force: false)
            XCTFail("Expected an error")
        } catch { XCTAssertEqual(error.localizedDescription, "That is not the right passphrase.") }
        XCTAssertTrue(try hidden().encryption.isLocked)

        try await storage.unlock(try hidden(), with: .passphrase("correct horse"), recursive: true, force: false)
        XCTAssertFalse(try hidden().encryption.isLocked)
        let options = try XCTUnwrap(try sent("pool.dataset.unlock")[1] as? [String: Any])
        XCTAssertEqual(options["datasets"] as? NSArray,
                       [["name": "tank/private", "recursive": true, "passphrase": "correct horse"]] as NSArray)
    }

    func testKeys() async throws {
        DemoServer.jobDuration = 0
        defer { DemoServer.jobDuration = nil }
        let storage = StorageViewModel()
        await storage.refreshDatasets()
        let work = try XCTUnwrap(storage.dataset(id: "tank/work"))
        let key = try await storage.exportKey(of: work)
        XCTAssertEqual(key, DemoServer.demoKey)
        XCTAssertTrue(DatasetSecret.isKey(key))
        XCTAssertFalse(DatasetSecret.isKey(String(key.dropLast()) + "g"))
        try await storage.changeKey(of: work, to: .generated)
        XCTAssertEqual(try sent("pool.dataset.change_key") as NSArray, ["tank/work", ["generate_key": true]] as NSArray)
        // A server with a stored key needs none from us.
        _ = try await network.unlockDataset(id: "tank/work", secret: nil, recursive: false, force: false)
        XCTAssertEqual((try sent("pool.dataset.unlock")[1] as? [String: Any])?["datasets"] as? NSArray, [] as NSArray)
    }

    func testCreatingAnEncryptedDataset() {
        var draft = DatasetDraft()
        draft.name = "vault"
        XCTAssertNil(draft.creation(parent: "tank")["encryption"])
        draft.secret = .passphrase("correct horse")
        let data = draft.creation(parent: "tank")
        XCTAssertEqual(data["inherit_encryption"] as? Bool, false)
        XCTAssertEqual(data["encryption_options"] as? [String: String], ["passphrase": "correct horse"])
    }

    func testCertificateDates() async throws {
        let demo = try await network.fetchCertificates()
        XCTAssertEqual(demo.first?.expiryLabel, "Expires in 12 days")
        XCTAssertEqual(Certificate.date("Tue Dec 22 10:00:00 2026"), Date(timeIntervalSince1970: 1_797_933_600))
        XCTAssertNotNil(Certificate.date("Fri Jan  1 10:00:00 2027"))
        // Once reported as expiring today.
        let undated = Certificate(id: 1, name: "a", commonName: "a", issuer: "", san: [], from: nil, until: nil,
                                  keyType: "RSA", keyLength: 2048)
        XCTAssertEqual(undated.expiryLabel, "Expiry unknown")
    }

    func testCronFrequencies() {
        XCTAssertEqual(CronSchedule(minute: "00", hour: "00", dow: "7").frequency, .weekly)
        XCTAssertEqual(CronSchedule(dow: "mon,fri").days, [1, 5])
        XCTAssertEqual(CronSchedule(dow: "0").days, [7])
        XCTAssertEqual(CronSchedule(minute: "15", hour: "*").frequency, .hourly)
        XCTAssertEqual(CronSchedule(dom: "1").frequency, .monthly)
        // What the simple choices would lose must stay as it is.
        for schedule in [CronSchedule(hour: "*/6"), CronSchedule(month: "1,7"), CronSchedule(dow: "1-5"),
                         CronSchedule(dom: "1", dow: "1"), CronSchedule(minute: "*/5", hour: "*")] {
            XCTAssertEqual(schedule.frequency, .custom)
            var same = schedule
            same.change(to: .custom)
            XCTAssertEqual(same, schedule)
        }
        var schedule = CronSchedule(minute: "*/5", hour: "*/6", month: "1")
        schedule.change(to: .monthly)
        XCTAssertEqual(schedule, CronSchedule(minute: "0", hour: "0", dom: "1"))
    }

    func testScrubSchedules() async throws {
        let model = DataProtectionViewModel()
        await model.refresh()
        let task = try XCTUnwrap(model.scrubTasks.first)
        XCTAssertEqual(task.poolID, 1)
        XCTAssertEqual(task.cron.days, [7])
        try await model.saveScrub(id: task.id, ["threshold": 10, "schedule": task.cron.parameters])
        let call = try sent("pool.scrub.update")
        XCTAssertEqual(call.first as? Int, 1)
        XCTAssertEqual((call.last as? [String: Any])?["threshold"] as? Int, 10)
        await model.deleteScrub(task)
        XCTAssertEqual(try sent("pool.scrub.delete") as NSArray, [1])
    }

    func testResilverPriority() async throws {
        var settings = try await network.fetchResilver()
        XCTAssertEqual(settings.end.text, "09:00")
        settings.days = [6, 7]
        settings.begin.hour = 20
        try await network.updateResilver(settings)
        XCTAssertEqual(try sent("pool.resilver.update") as NSArray,
                       [["enabled": true, "begin": "20:00", "end": "09:00", "weekday": [6, 7]] as [String: Any]] as NSArray)
    }

    func testScrubCanBePausedAndStopped() async throws {
        let storage = StorageViewModel()
        await storage.refresh()
        func backup() throws -> StoragePool { try XCTUnwrap(storage.pools.first { $0.name == "backup-pool" }) }
        _ = try await network.scrubPool(name: "backup-pool")
        await storage.refreshScans()
        XCTAssertEqual(try backup().scan?.isRunning, true)
        XCTAssertNotNil(try backup().disks.first?.temperature)   // refreshing progress keeps disk details
        await storage.pauseScrub(of: try backup())
        XCTAssertEqual(try backup().scan?.isPaused, true)
        XCTAssertEqual(try sent("pool.scrub.scrub") as NSArray, ["backup-pool", "PAUSE"])
        await storage.stopScrub(of: try backup())
        XCTAssertEqual(try backup().scan?.isRunning, false)
    }

    func testOnlyUnusedDisksCanBeWiped() async throws {
        DemoServer.sentParams["disk.wipe"] = nil
        let storage = StorageViewModel()
        await storage.refresh()
        let used = try XCTUnwrap(storage.disks.first { $0.id == "sda" })
        // sdj still holds the data of an exported pool.
        let exported = try XCTUnwrap(storage.disks.first { $0.id == "sdj" })
        for disk in [used, exported] {
            do {
                _ = try await storage.startWipe(disk, mode: .quick)
                XCTFail("\(disk.id) must not be wiped")
            } catch { XCTAssertEqual(error.localizedDescription, "\(disk.id) belongs to a pool, so it was not wiped.") }
        }
        XCTAssertNil(DemoServer.sentParams["disk.wipe"])
        let spare = try XCTUnwrap(storage.disks.first { $0.id == "sdg" })
        _ = try await storage.startWipe(spare, mode: .zeros)
        XCTAssertEqual(try sent("disk.wipe") as NSArray, ["sdg", "FULL"])
    }

    func testDiskSettingsSendOnlyChanges() async throws {
        let storage = StorageViewModel()
        await storage.refresh()
        let old = try XCTUnwrap(storage.disks.first { $0.id == "sda" }?.settings)
        var new = old
        new.standby = "30"
        try await storage.updateDisk(old, to: new)
        XCTAssertEqual(try sent("disk.update") as NSArray, ["{serial}DEMO-SDA", ["hddstandby": "30"]] as NSArray)
    }

    func testUnixMode() {
        var mode = UnixMode(0o40755)
        XCTAssertEqual(mode.octal, "755")
        XCTAssertEqual(mode.words(for: 1), "Read, Execute")
        mode[1, 1] = true
        mode[2, 0] = false
        mode[2, 2] = false
        XCTAssertEqual(mode.octal, "770")
        XCTAssertEqual(UnixMode(0o42770).octal, "2770")   // the set-group bit survives
        XCTAssertEqual(UnixMode(0o7).octal, "007")
    }

    func testAccessListSurvivesSavingUnchanged() async throws {
        let acl = try await network.fetchACL(path: "/mnt/tank/media")
        XCTAssertEqual(acl.kind, .nfs4)
        XCTAssertFalse(acl.isTrivial)
        XCTAssertEqual(acl.entries.map(\.title), ["Owner", "Owning Group", "Everyone", "family", "User 3001"])
        XCTAssertEqual(acl.entries.last?.summary, "Custom (3 of 5)")
        _ = try await network.setACL(path: "/mnt/tank/media", kind: acl.kind, entries: acl.entries, user: nil, group: nil,
                                     scope: PermissionScope(recursive: false, childDatasets: true))
        let call = try XCTUnwrap(try sent("filesystem.setacl").first as? [String: Any])
        XCTAssertNil(call["user"])
        XCTAssertEqual(call["options"] as? [String: Bool], ["recursive": false, "traverse": false])   // traverse alone is refused
        let entries = try XCTUnwrap(call["dacl"] as? [[String: Any]])
        XCTAssertEqual(entries[3] as NSDictionary, ["tag": "GROUP", "id": 3000, "type": "ALLOW", "perms": ["BASIC": "MODIFY"],
                                                    "flags": ["BASIC": "INHERIT"]] as NSDictionary)
        XCTAssertEqual(entries[4]["type"] as? String, "DENY")
        XCTAssertEqual((entries[4]["perms"] as? [String: Bool])?["DELETE"], true)
        XCTAssertNil(entries[0]["id"])
    }

    func testPosixListAndUnixPermissions() async throws {
        let acl = try await network.fetchACL(path: "/mnt/tank/work")
        XCTAssertEqual(acl.kind, .posix)
        XCTAssertEqual(acl.entries.filter(\.isDefault).count, 3)
        XCTAssertEqual(acl.entries.first?.summary, "Read, Write, Execute")
        XCTAssertNil(acl.entries[0].parameters(for: .posix)["type"])
        _ = try await network.setMode(path: "/mnt/tank/work", mode: UnixMode(0o750), user: "alex", group: nil,
                                      scope: PermissionScope(recursive: true, childDatasets: false))
        XCTAssertEqual(try sent("filesystem.setperm") as NSArray,
                       [["path": "/mnt/tank/work", "mode": "750", "user": "alex",
                         "options": ["stripacl": true, "recursive": true, "traverse": false]] as [String: Any]] as NSArray)
        let presets = try await network.fetchACLPresets(path: "/mnt/tank/work")
        XCTAssertEqual(presets.first?.title, "NFSv4 Open")
    }

    func testPoolMembersKeepTheirGuid() async throws {
        let storage = StorageViewModel()
        await storage.refresh()
        let pool = try XCTUnwrap(storage.pools.first { $0.name == "backup-pool" })
        XCTAssertEqual(pool.vdevs.first?.layout, "MIRROR")
        XCTAssertEqual(pool.vdevs.first?.guid, "299")
        // The details of the disk are merged in without losing its place in the pool.
        let disk = try XCTUnwrap(pool.vdevs.first?.disks.first)
        XCTAssertEqual(disk.member?.guid, "2000")
        XCTAssertEqual(disk.member?.status, .removed)
        XCTAssertNotNil(disk.settings)
    }

    func testDiskOperationsSendTheRightNames() async throws {
        let unused = try await network.fetchUnusedDisks()
        let spare = try XCTUnwrap(unused.first)
        _ = try await network.replaceDisk(pool: 2, guid: "2000", with: spare, force: true)
        XCTAssertEqual(try sent("pool.replace") as NSArray,
                       [2, ["label": "2000", "disk": "{serial}DEMO-SDG", "force": true] as [String: Any]] as NSArray)
        // Attaching wants the device name where replacing wants the identifier.
        _ = try await network.attachDisk(pool: 2, vdev: "299", disk: spare)
        XCTAssertEqual(try sent("pool.attach") as NSArray, [2, ["target_vdev": "299", "new_disk": "sdg"]] as NSArray)
    }

    func testRemovableVdevs() {
        func vdev(_ type: VDEVType, _ layout: String) -> VDEV {
            VDEV(id: UUID().uuidString, type: type, status: .online, disks: [], guid: "1", layout: layout)
        }
        func pool(_ vdevs: [VDEV]) -> StoragePool {
            StoragePool(id: 1, name: "p", status: .online, usedBytes: 0, totalBytes: 1, freeBytes: 1, vdevs: vdevs, disks: [],
                        readErrors: 0, writeErrors: 0, checksumErrors: 0)
        }
        let mirror = vdev(.data, "MIRROR"), raid = vdev(.data, "RAIDZ2"), cache = vdev(.cache, "DISK"), special = vdev(.special, "MIRROR")
        XCTAssertFalse(pool([mirror]).canRemove(mirror))             // never the last one
        XCTAssertTrue(pool([mirror, mirror]).canRemove(mirror))
        XCTAssertFalse(pool([raid, raid]).canRemove(raid))
        XCTAssertFalse(pool([raid, special]).canRemove(special))
        XCTAssertTrue(pool([raid, cache]).canRemove(cache))
        XCTAssertNil(cache.extendTitle)
    }

    func testExportAndImport() async throws {
        DemoServer.jobDuration = 0
        defer { DemoServer.jobDuration = nil }
        let attachments = try await network.poolAttachments(id: 2)
        XCTAssertEqual(attachments.first, "SMB Share: media, private")
        _ = try await network.exportPool(id: 2, destroy: false, deleteConfiguration: false, restartServices: true)
        XCTAssertEqual(try sent("pool.export") as NSArray, [2, ["destroy": false, "cascade": false, "restart_services": true]] as NSArray)
        var pools = try await network.fetchPools()
        XCTAssertEqual(pools.map(\.name), ["tank"])
        let found = try await network.jobResult(try await network.findImportablePools(), as: [ImportablePool].self)
        let backup = try XCTUnwrap(found.first { $0.name == "backup-pool" })
        _ = try await network.importPool(guid: backup.guid)
        pools = try await network.fetchPools()
        XCTAssertEqual(pools.count, 2)
    }

    func testPoolLayout() async throws {
        let disks = try await network.fetchUnusedDisks()
        XCTAssertEqual(disks.map(\.name), ["sdg", "sdh", "sdi", "sdj"])
        let size = try XCTUnwrap(disks[0].size)
        var layout = PoolLayout()
        layout[.data] = .init(layout: .mirror, disks: disks, width: 2)
        XCTAssertTrue(layout.problems.isEmpty)
        XCTAssertEqual(layout[.data].usableBytes, 2 * size)
        let vdevs = try XCTUnwrap(layout.parameters["data"] as? [[String: Any]])
        XCTAssertEqual(vdevs as NSArray, [["type": "MIRROR", "disks": ["sdg", "sdh"]], ["type": "MIRROR", "disks": ["sdi", "sdj"]]] as NSArray)

        layout[.data].width = 3
        XCTAssertEqual(layout.problems, ["Data: 4 disks cannot be split into groups of 3."])
        layout[.data] = .init(layout: .raidz2, disks: disks, width: 4)
        XCTAssertEqual(layout[.data].usableBytes, 2 * size)
        layout[.data] = .init(layout: .raidz3, disks: disks, width: 4)
        XCTAssertEqual(layout.problems.count, 1)
        layout[.data] = .init(layout: .draid1, disks: disks, draidData: 2, draidSpares: 1)
        XCTAssertTrue(layout.problems.isEmpty)
        XCTAssertEqual((layout.parameters["data"] as? [[String: Any]])?.first?["draid_spare_disks"] as? Int, 1)

        layout[.data] = .init(layout: .mirror, disks: Array(disks.prefix(2)), width: 2)
        layout[.special] = .init(layout: .stripe, disks: [disks[2]])
        XCTAssertEqual(layout.problems, ["Metadata: needs protection too when the data has it."])
        layout[.special].disks = []
        layout[.spare] = .init(layout: .stripe, disks: [disks[3]])
        XCTAssertEqual(layout.parameters["spares"] as? [String], ["sdj"])
        XCTAssertNil(layout.parameters["special"])
    }

    func testCreatingAndExtendingAPool() async throws {
        let topology = Data(#"{"data":[{"type":"STRIPE","disks":["sdg"]}]}"#.utf8)
        _ = try await network.createPool(name: "fast", topology: topology, secret: .generated)
        let call = try XCTUnwrap(try sent("pool.create").first as? [String: Any])
        XCTAssertEqual(call["encryption"] as? Bool, true)
        XCTAssertEqual(call["encryption_options"] as? [String: Bool], ["generate_key": true])
        // Adding only a cache still has to name "data".
        var layout = PoolLayout()
        layout[.cache] = .init(layout: .stripe, disks: try await network.fetchUnusedDisks().suffix(1))
        _ = try await network.addToPool(id: 1, topology: try JSONSerialization.data(withJSONObject: layout.parameters))
        XCTAssertEqual(try sent("pool.update") as NSArray,
                       [1, ["topology": ["data": [], "cache": [["type": "STRIPE", "disks": ["sdj"]]]]]] as NSArray)
        do {
            try await network.validatePoolName("1st")
            XCTFail("Expected an error")
        } catch {}
    }

    func testSelfEncryptingDrives() async throws {
        let disks = try await network.fetchDisks()
        XCTAssertEqual(disks.filter { $0.settings?.isSelfEncrypting == true }.map(\.id), ["sdh", "sdi"])
        let locked = try await network.driveLock(name: "sdh")
        XCTAssertEqual(locked, .locked)
        let plain = try await network.driveLock(name: "sda")
        XCTAssertNil(plain)

        // An empty field must not be sent as an empty password.
        try await network.setUpDrive(name: "sdi", password: nil)
        XCTAssertEqual(try sent("disk.setup_sed") as NSArray, [["name": "sdi"]])
        try await network.unlockDrive(name: "sdh", password: "secret")
        XCTAssertEqual(try sent("disk.unlock_sed") as NSArray, [["name": "sdh", "password": "secret"]])

        DemoServer.sentParams["disk.reset_sed"] = nil
        let storage = StorageViewModel()
        do {
            try await storage.resetDrive(try XCTUnwrap(disks.first { $0.id == "sda" }), psid: "ABC")
            XCTFail("A disk of a pool must not be reset")
        } catch {}
        XCTAssertNil(DemoServer.sentParams["disk.reset_sed"])
        try await storage.resetDrive(try XCTUnwrap(disks.first { $0.id == "sdh" }), psid: "ABC")
        XCTAssertEqual(try sent("disk.reset_sed") as NSArray, [["name": "sdh", "psid": "ABC"]])
    }

    func testStorageTier() async throws {
        let datasets = try await network.fetchDatasets()
        let tank = try XCTUnwrap(datasets.first { $0.id == "tank" })
        XCTAssertEqual(tank.tier?.tierType, .regular)
        XCTAssertNil(datasets.first { $0.id == "backup-pool" }?.tier)
        try await network.setTier(dataset: "tank/media", .performance, moveExisting: true)
        XCTAssertEqual(try sent("zfs.tier.dataset_set_tier") as NSArray,
                       [["dataset_name": "tank/media", "tier_type": "PERFORMANCE", "move_existing_data": true] as [String: Any]] as NSArray)
    }

    func testDraftSendsOnlyChanges() throws {
        let json = Data(#"{"some_key":{"inner_key":[1,2.5,"a",true,null]},"count":3,"on":false}"#.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase   // as the app decodes
        let old = try decoder.decode(Draft.self, from: json)
        XCTAssertEqual(old["some_key"].object?["inner_key"], .array([.int(1), .double(2.5), .string("a"), .bool(true), .null]))
        XCTAssertEqual(old["count"], .int(3))
        XCTAssertEqual(old["on"], .bool(false))
        var new = old
        XCTAssertTrue(new.changes(from: old).isEmpty)
        new["on"] = .bool(true)
        XCTAssertEqual(new.changes(from: old), Draft(["on": .bool(true)]))
    }

    func testSMBShareChanges() async throws {
        let shares = try await network.fetchSMBShares()
        let old = try XCTUnwrap(shares.first).settings
        var new = old
        new["comment"] = .string("Hello")
        XCTAssertEqual(SMBShare.changes(to: new, from: old), Draft(["comment": .string("Hello")]))

        // The options are replaced as a whole, so the ones left alone must be sent too.
        new = old
        var options = try XCTUnwrap(new["options"].object)
        options["aapl_name_mangling"] = .bool(true)
        new["options"] = .object(options)
        let sent = SMBShare.changes(to: new, from: old)
        XCTAssertEqual(Set(sent.values.keys), ["options", "purpose"])
        XCTAssertEqual(sent["options"].object?["hostsallow"], .array([]))
        XCTAssertEqual(sent["options"].object?["purpose"], .string("DEFAULT_SHARE"))

        // Options of the old purpose must not go along, nor those left empty.
        new["purpose"] = .string("TIME_LOCKED_SHARE")
        new["options"] = .object(["grace_period": .null])
        XCTAssertEqual(SMBShare.changes(to: new, from: old)["options"], .object(["purpose": .string("TIME_LOCKED_SHARE")]))
    }

    func testSMBAccessAndSessions() async throws {
        var entries = try await network.fetchSMBAccess(share: "media")
        XCTAssertEqual(entries.map(\.name), ["Everyone", "alex"])
        XCTAssertEqual(entries.map(\.level), [.read, .full])
        entries.append(SMBAccess(SMBAccount(name: "family", number: 3000, isGroup: true)))
        try await network.setSMBAccess(share: "media", entries)
        let call = try XCTUnwrap(try sent("sharing.smb.setacl").first as? [String: Any])
        XCTAssertEqual(call["share_acl"] as? NSArray, [
            ["ae_who_sid": "S-1-1-0", "ae_perm": "READ", "ae_type": "ALLOWED"],
            ["ae_who_sid": "S-1-5-21-1-2-3-3000", "ae_perm": "FULL", "ae_type": "ALLOWED"],
            ["ae_who_id": ["id_type": "GROUP", "id": 3000] as [String: Any], "ae_perm": "CHANGE", "ae_type": "ALLOWED"] as [String: Any]] as NSArray)
        // A level this app cannot express must not be dropped silently.
        entries[0].level = nil
        do {
            try await network.setSMBAccess(share: "media", entries)
            XCTFail("Expected an error")
        } catch {}

        let sessions = try await network.fetchSMBSessions()
        XCTAssertEqual(sessions.first?.user, "alex")
        XCTAssertEqual(sessions.first?.dialect, "SMB 3.11")
        XCTAssertEqual(sessions.first?.isEncrypted, false)
        XCTAssertEqual(sessions.first?.shares, ["media"])
    }

    func testNFSExportsAndClients() async throws {
        let shares = try await network.fetchNFSShares()
        let share = try XCTUnwrap(shares.first)
        XCTAssertEqual(share.networksDisplay, "192.0.2.0/24")
        XCTAssertEqual(share.mapallUser, "alex")
        let clients = try await network.fetchNFSClients()
        XCTAssertEqual(clients.map(\.address), ["192.0.2.61", "192.0.2.60"])

        let shared = SharesViewModel()
        try await shared.save("sharing.nfs", id: 1, Draft(["mapall_user": .null, "ro": .bool(true)]))
        XCTAssertEqual(try sent("sharing.nfs.update") as NSArray, [1, ["mapall_user": NSNull(), "ro": true] as [String: Any]] as NSArray)
    }

    func testNVMeSubsystemPartsAreJoined() async throws {
        let shares = SharesViewModel()
        await shares.refresh(force: true)
        XCTAssertTrue(shares.failures.isComplete)
        let id = try XCTUnwrap(shares.nvmeSubsystems.first?["id"].int)
        XCTAssertEqual(shares.nvmeNamespaces.first?["subsys"].object?["id"]?.int, id)
        XCTAssertEqual(shares.nvmePorts.map(ObjectType.nvmePort.title), ["Every IPv4 address, port 4420", "192.0.2.10, port 4420"])

        let type = ObjectType.nvmeNamespace(in: id)
        var draft = type.blank
        XCTAssertFalse(type.isValid(draft))
        draft["device_path"] = .string("zvol/tank/a")
        draft["filesize"] = .int(1)
        XCTAssertTrue(type.isValid(draft))
        XCTAssertFalse(type.prepare(draft).has("filesize"))
        XCTAssertEqual(type.prepare(draft)["subsys_id"].int, id)

        try await network.removeForced("nvmet.subsys.delete", id: 1)
        XCTAssertEqual(try sent("nvmet.subsys.delete") as NSArray, [1, ["force": true]] as NSArray)
    }

    func testOwnAccountCannotBeLockedOut() async throws {
        let users = try await network.fetchUsers(), groups = try await network.fetchGroups()
        func lockout(_ name: String = "admin", password: Bool = false, key: Int64? = 7) -> LockoutGuard {
            LockoutGuard(username: name, usesPassword: password, keyID: key, users: users, groups: groups)
        }
        let admin = try XCTUnwrap(users.first { $0.username == "admin" }).settings
        let alex = try XCTUnwrap(users.first { $0.username == "alex" }).settings
        XCTAssertNotNil(lockout().userProblem(admin, changes: nil))
        XCTAssertNotNil(lockout().userProblem(admin, changes: Draft(["locked": .bool(true)])))
        XCTAssertNotNil(lockout().userProblem(admin, changes: Draft(["groups": .array([])])))
        XCTAssertNil(lockout().userProblem(admin, changes: Draft(["groups": .array([.int(40), .int(71)])])))
        XCTAssertNil(lockout().userProblem(admin, changes: Draft(["password": .string("new")])))
        XCTAssertNotNil(lockout(password: true).userProblem(admin, changes: Draft(["password": .string("new")])))
        XCTAssertNotNil(lockout(password: true).userProblem(admin, changes: Draft(["password_disabled": .bool(true)])))
        XCTAssertNil(lockout().userProblem(alex, changes: nil))
        XCTAssertNil(lockout().userProblem(alex, changes: Draft(["locked": .bool(true)])))
        // While it is unknown who is signed in, every administrator is protected.
        XCTAssertNotNil(lockout("").userProblem(admin, changes: nil))
        XCTAssertNil(lockout("").userProblem(alex, changes: nil))

        let admins = try XCTUnwrap(groups.first { $0.name == "builtin_administrators" }).settings
        XCTAssertNotNil(lockout().groupProblem(admins, changes: Draft(["users": .array([.int(71)])])))
        XCTAssertNil(lockout().groupProblem(admins, changes: Draft(["users": .array([.int(70), .int(71)])])))

        let type = ObjectType.privilege(lockout())
        let privileges = try await network.call(method: "privilege.query", as: [Draft].self).map(type.normalize)
        XCTAssertEqual(privileges[0]["local_groups"], .array([.int(544)]))
        XCTAssertNotNil(type.refusal(privileges[0], Draft(["local_groups": .array([.int(3000)])])))
        XCTAssertNil(type.refusal(privileges[0], Draft(["local_groups": .array([.int(544), .int(3000)])])))
        XCTAssertNil(type.refusal(privileges[1], Draft(["roles": .array([])])))
        XCTAssertNotNil(type.refusal(privileges[0], nil))

        XCTAssertEqual(LockoutGuard.keyID(of: "7-abc"), 7)
        let key = Draft(["id": .int(7)])
        XCTAssertNotNil(lockout().keyProblem(key, changes: nil))
        XCTAssertNotNil(lockout().keyProblem(key, changes: Draft(["reset": .bool(true)])))
        XCTAssertNil(lockout().keyProblem(key, changes: Draft(["name": .string("a")])))
        XCTAssertNil(lockout(key: 8).keyProblem(key, changes: nil))
        XCTAssertNil(lockout(password: true).keyProblem(key, changes: nil))
    }

    func testAccountsSendWhatTheServerTakes() async throws {
        let users = try await network.fetchUsers()
        XCTAssertEqual(users.first { $0.username == "alex" }?.settings["group"], .int(71))
        let type = ObjectType.user(LockoutGuard(username: "admin", usesPassword: false, keyID: nil, users: users, groups: []))
        var draft = type.blank
        draft["username"] = .string("sam"); draft["full_name"] = .string("Sam")
        XCTAssertFalse(type.isValid(draft))
        draft["password"] = .string("secret")
        draft["group"] = .int(3)
        XCTAssertTrue(type.isValid(draft))
        XCTAssertFalse(type.prepare(draft).has("group"))
        XCTAssertFalse(type.prepare(Draft(["password": .string("")])).has("password"))
        let code = try await network.renewTwoFactor(for: "alex")
        XCTAssertEqual(code.items.first?.value, "DEMOSECRETONLY")
        XCTAssertEqual(try sent("user.renew_2fa_secret") as NSArray, ["alex", ["otp_digits": 6, "interval": 30]] as NSArray)
        XCTAssertEqual(ObjectType.roleTitle("SHARING_SMB_WRITE"), "Sharing SMB write")
    }

    func testDirectoryJoinSendsWhatEachServiceNeeds() {
        var join = DirectoryJoin(config: Draft(["service_type": .null, "credential": .null]))
        XCTAssertFalse(join.isComplete)
        join.configuration["domain"] = .string("example.test")
        join.configuration["hostname"] = .string("demo-nas")
        join.username = "administrator"; join.password = "secret"
        XCTAssertTrue(join.isComplete)
        XCTAssertEqual(join.update["credential"], .object(["credential_type": .string("KERBEROS_USER"), "username": .string("administrator"), "password": .string("secret")]))
        XCTAssertEqual(join.update["configuration"].object?["service_type"], .string("ACTIVEDIRECTORY"))

        join.reset(to: .ldap)
        XCTAssertFalse(join.isComplete)
        join.configuration["server_urls"] = .array([.string("ldaps://ldap.example.test")])
        join.configuration["basedn"] = .string("dc=example,dc=test")
        join.credentialType = "LDAP_ANONYMOUS"
        XCTAssertTrue(join.isComplete)
        XCTAssertEqual(join.update["credential"], .object(["credential_type": .string("LDAP_ANONYMOUS")]))
        XCTAssertFalse(join.update["configuration"].object?.keys.contains("domain") ?? true)

        // Editing keeps the saved credential and settings the form does not show.
        let saved = Draft(["service_type": .string("ACTIVEDIRECTORY"), "credential": .object(["credential_type": .string("KERBEROS_PRINCIPAL")]),
                           "configuration": .object(["domain": .string("a.test"), "hostname": .string("nas"), "idmap": .object(["x": .int(1)])])])
        let edit = DirectoryJoin(config: saved)
        XCTAssertTrue(edit.isComplete)
        XCTAssertFalse(edit.update.has("credential"))
        XCTAssertEqual(edit.update["configuration"].object?["idmap"], .object(["x": .int(1)]))
    }

    func testTaskFormsSendWhatTheServerTakes() async throws {
        // A new schedule leaves the time window alone, and an untouched task has no changes.
        let task = try await network.fetchDraft("pool.snapshottask", id: 1)
        var edited = task
        edited.schedule = task.schedule
        XCTAssertTrue(edited.changes(from: task).isEmpty)
        edited.schedule.hour = "5"
        let changes = edited.changes(from: task)
        XCTAssertEqual(changes["schedule"].object?["hour"], .string("5"))
        XCTAssertEqual(changes["schedule"].object?["end"], .string("23:59"))
        let losing = try await network.snapshotsLosingRetention(task: 1, changes: changes)
        XCTAssertEqual(losing, 2)
        XCTAssertEqual(try sent("pool.snapshottask.update_will_change_retention_for").count, 2)
        _ = try await network.snapshotsLosingRetention(task: 1, changes: nil)
        XCTAssertEqual(try sent("pool.snapshottask.delete_will_change_retention_for").count, 1)

        let rsync = ObjectType.rsync.normalize(try await network.fetchDraft("rsynctask", id: 1))
        XCTAssertFalse(rsync.has("job"))
        XCTAssertFalse(rsync.has("dataset"))
        XCTAssertTrue(ObjectType.rsync.isValid(rsync))
        let linked = ObjectType.rsync.normalize(Draft(["ssh_credentials": .object(["id": .int(2), "name": .string("x")])]))
        XCTAssertEqual(linked["ssh_credentials"], .int(2))
    }

    func testSSHSetupSendsOneKindOfSetup() {
        var setup = SSHSetup()
        setup.name = "Backup"
        XCTAssertFalse(setup.isComplete)
        setup.automatic["url"] = .string("https://nas.example.test")
        setup.automatic["password"] = .string("secret")
        XCTAssertTrue(setup.isComplete)
        XCTAssertFalse(setup.parameters.has("manual_setup"))
        XCTAssertEqual(setup.parameters["private_key"], .object(["generate_key": .bool(true), "name": .string("Backup Key")]))

        setup.isAutomatic = false
        setup.key = 1
        setup.manual["host"] = .string("backup.example.test")
        XCTAssertFalse(setup.isComplete, "The host key must be known first")
        setup.manual["remote_host_key"] = .string("ssh-ed25519 AAAA")
        XCTAssertTrue(setup.isComplete)
        XCTAssertFalse(setup.parameters.has("semi_automatic_setup"))
        XCTAssertEqual(setup.parameters["private_key"], .object(["generate_key": .bool(false), "existing_key_id": .int(1)]))

        // The value ssh-keygen -lf prints for this key.
        let key = "host ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
        XCTAssertEqual(SSHCredential.fingerprints(of: "# comment\n" + key), ["ed25519 SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU"])
    }

    func testReplicationClearsWhatTheDirectionCannotUse() async throws {
        let type = ObjectType.replication
        let saved = type.normalize(try await network.fetchDraft("replication", id: 1))
        XCTAssertEqual(saved["ssh_credentials"], .int(2))
        XCTAssertEqual(saved["periodic_snapshot_tasks"], .array([.int(1)]))
        XCTAssertFalse(saved.has("job"))
        XCTAssertTrue(type.isValid(saved))
        XCTAssertEqual(type.normalize(saved), saved, "Must not lose numbers that are already plain")

        var pull = saved
        ReplicationFields.change(&pull, isLocal: false, isPull: true)
        XCTAssertEqual(pull["periodic_snapshot_tasks"], .array([]))
        XCTAssertEqual(pull.strings("naming_schema"), ["auto-%Y-%m-%d_%H-%M"])
        XCTAssertFalse(type.isValid(pull), "The source is on the other server now, and it needs a schedule")
        pull["source_datasets"] = .array([.string("vault")])
        pull["schedule"] = .object(["hour": .string("1")])
        XCTAssertTrue(type.isValid(pull))

        var local = saved
        ReplicationFields.change(&local, isLocal: true, isPull: false)
        XCTAssertEqual(local["ssh_credentials"], .null)
        XCTAssertFalse(local.has("netcat_active_side"), "Settings the server did not report must not be made up")
        XCTAssertTrue(type.isValid(local))
        XCTAssertEqual(ReplicationFields.newKey().count, 64)
    }

    func testCloudFormsSendWhatTheServerTakes() async throws {
        let providers = try await network.fetchCloudProviders()
        XCTAssertTrue(try XCTUnwrap(providers.first { $0.name == "S3" }).takes("storage_class"))
        XCTAssertEqual(CloudField.blank("SFTP").object?["port"], .int(22))
        XCTAssertEqual(CloudField.blank("SFTP").object?["pass"], .null)
        XCTAssertFalse(ObjectType.cloudCredential.isValid(Draft(["name": .string("x"), "provider": CloudField.blank("B2")])))

        let sync = ObjectType.cloudTask(isBackup: false)
        let task = sync.normalize(try await network.fetchDraft("cloudsync", id: 1))
        XCTAssertEqual(task["credentials"], .int(1))
        XCTAssertFalse(task.has("locked"))
        XCTAssertTrue(sync.isValid(task))
        let backup = ObjectType.cloudTask(isBackup: true)
        let saved = backup.normalize(try await network.fetchDraft("cloud_backup", id: 1))
        XCTAssertFalse(saved.has("absolute_paths"), "It cannot be changed later")
        XCTAssertTrue(backup.isValid(saved))
        XCTAssertFalse(backup.isValid(backup.blank))

        _ = try await network.runCloudSyncTask(id: 1, isTest: true)
        XCTAssertEqual((try sent("cloudsync.sync").last as? [String: Any])?["dry_run"] as? Bool, true)
        XCTAssertEqual(CloudBackupRestoreForm.pattern("a[1]*.txt"), "/a\\[1\\]\\*.txt")
    }

    func testAppSchemaDecidesWhatIsAskedAndSent() async throws {
        let params = try JSONSerialization.data(withJSONObject: ["home-assistant", ["train": "community"]] as [Any])
        let found = try await network.call(method: "catalog.get_app_details", params: params, as: CatalogVersions.self)
        XCTAssertEqual(found.sorted.map(\.name), ["1.10.0", "1.9.0"], "1.10 is newer than 1.9")
        let questions = try XCTUnwrap(found.sorted.first?.details.schema).questions
        var answers = AppQuestion.initial(of: questions)
        XCTAssertEqual(AppQuestion.problems(in: answers, for: questions), ["Server name"])

        answers["player"] = .object(["title": .string("Den"), "password": .string(""), "secret": .string("kept")])
        XCTAssertEqual(AppQuestion.problems(in: answers, for: questions), [])
        var sent = AppQuestion.payload(answers, for: questions)
        XCTAssertEqual(sent["player"]?.object?["secret"], .string("kept"), "Hidden settings keep their value")
        XCTAssertEqual(sent["network"], .object(["mode": .string("published"), "port": .int(30013)]))

        // A question that no longer applies is neither checked nor sent.
        answers["network"] = .object(["mode": .string("none"), "port": .int(0)])
        XCTAssertEqual(AppQuestion.problems(in: answers, for: questions), [])
        sent = AppQuestion.payload(answers, for: questions)
        XCTAssertEqual(sent["network"], .object(["mode": .string("none")]))
        answers["network"] = .object(["mode": .string("published"), "port": .int(70000)])
        XCTAssertEqual(AppQuestion.problems(in: answers, for: questions), ["Port number"])

        answers["storage"] = .array([.object(["read_only": .bool(false)])])
        XCTAssertTrue(AppQuestion.problems(in: answers, for: questions).contains("Folder on the server"))

        // The installed app's own bookkeeping is not sent back.
        let config = try await network.call(method: "app.config", params: JSONSerialization.data(withJSONObject: ["jellyfin"]), as: Draft.self)
        XCTAssertNil(AppQuestion.payload(config.values, for: questions)["ix_context"])
    }

    func testDeviceDraftsSendOnlyWhatTheServerTakes() throws {
        let type = ObjectType.device(.disk, of: .vm, id: 7)
        var device = type.blank
        XCTAssertFalse(type.isValid(device), "A new zvol needs a name")
        var attributes = Draft(device["attributes"].object ?? [:])
        attributes["zvol_name"] = .string("tank/")
        XCTAssertFalse(DeviceKind.disk.isValid(attributes))
        attributes["zvol_name"] = .string("tank/web")
        device["attributes"] = .object(attributes.values)
        XCTAssertTrue(type.isValid(device))
        var sent = Draft(type.prepare(device)["attributes"].object ?? [:])
        XCTAssertEqual(sent["path"], .null)
        XCTAssertEqual(sent["dtype"], .string("DISK"))
        XCTAssertEqual(type.prepare(device)["vm"], .int(7))

        attributes["create_zvol"] = .bool(false)
        attributes["path"] = .string("/dev/zvol/tank/old")
        device["attributes"] = .object(attributes.values)
        sent = Draft(type.prepare(device)["attributes"].object ?? [:])
        XCTAssertFalse(sent.has("zvol_name") || sent.has("zvol_volsize") || sent.has("create_zvol"), "The server refuses these with an existing zvol")
        XCTAssertFalse(DeviceKind.filesystem.isValid(Draft(["source": .string("/mnt/tank/a"), "target": .string("/")])), "Must not cover the container's own files")
    }

    func testContainerFiguresAndImages() async throws {
        let event = try XCTUnwrap(DemoServer.streamEvent("container.metrics"))
        let use = try XCTUnwrap(ContainerUse(event: event, container: 1))
        XCTAssertEqual(use.cpu, 4)
        XCTAssertEqual(use.memory, 96 * 1_048_576)
        XCTAssertNil(ContainerUse(event: event, container: 2))
        let images = try await network.call(method: "container.image.query_registry", as: [ContainerImage].self)
        XCTAssertEqual(images.map(\.title), ["Alpine 3.22", "Debian trixie", "Debian trixie", "Ubuntu noble (cloud)"])
        XCTAssertEqual(images.first?.latest, "20261221_05:24")
    }

    func testComposeFileIsWrittenAsYAML() {
        let config = JSONValue.object(["services": .object(["web": .object([
            "image": .string("nginx:latest"), "ports": .array([.string("80:80")]), "restart": .string("no"), "command": .array([]),
            "volumes": .array([.object(["source": .string("/mnt/tank"), "read_only": .bool(true)])])])])])
        XCTAssertEqual(YAML.text(config), """
        services:
          web:
            command: []
            image: "nginx:latest"
            ports:
              - "80:80"
            restart: "no"
            volumes:
              - read_only: true
                source: /mnt/tank
        """)
    }

    func testS3KeySecretAndGrants() async throws {
        let answer = try await network.submit("s3.accesskey.create", id: nil, Draft(["name": .string("a")]))
        let secrets = try XCTUnwrap(ObjectType.s3Key.secrets(answer))
        XCTAssertEqual(secrets.items.map(\.value), ["DEMOKEY0000000000001", "demo-secret-not-real"])
        XCTAssertNil(ObjectType.s3Key.secrets(Draft(["access_key": .string("a")])))
        _ = try await network.submit("s3.accesskey.update", id: 1, Draft(["rotate": .bool(true)]))
        XCTAssertEqual(try sent("s3.accesskey.update") as NSArray, [1, ["rotate": true]] as NSArray)

        let bucket = Draft(["grants": .array([.object(["principal_type": .string("USER"), "xid": .int(3000), "access": .string("DENY"), "name": .string("alex")])])])
        XCTAssertEqual(ObjectType.s3Bucket.prepare(bucket)["grants"].array?.first?.object?.keys.sorted(), ["access", "principal_type", "xid"])
        XCTAssertFalse(ObjectType.s3Bucket.prepare(Draft(["enabled": .bool(true)])).has("grants"))
        let found = try await network.findFiles(named: "report", in: "/mnt")
        XCTAssertEqual(found.first?.text("name"), "report.pdf")
        let query = try XCTUnwrap(try sent("truesearch.query").first as? [String: Any])
        XCTAssertNotEqual(query["path"] as? String, "/mnt")    // refused by the server
    }

    func testISCSISetupCreatesEverythingOnce() async throws {
        let setup = ISCSISetup(name: "backup", volume: .new(parent: "tank", bytes: 1 << 30), portal: nil,
                               initiators: ["iqn.1993-08.org.example:host1"], startsService: false)
        XCTAssertTrue(setup.isComplete)
        var done = ISCSISetup.Done()
        try await setup.run(&done)
        XCTAssertEqual(done.volume, "tank/backup")
        XCTAssertTrue(done.isLinked)
        let volume = try XCTUnwrap(try sent("pool.dataset.create").first as? [String: Any])
        XCTAssertEqual(volume["type"] as? String, "VOLUME")
        XCTAssertEqual(volume["volsize"] as? Int, 1 << 30)
        let extent = try XCTUnwrap(try sent("iscsi.extent.create").first as? [String: Any])
        XCTAssertEqual(extent["disk"] as? String, "zvol/tank/backup")
        let target = try XCTUnwrap(try sent("iscsi.target.create").first as? [String: Any])
        let group = try XCTUnwrap((target["groups"] as? [[String: Any]])?.first)
        XCTAssertEqual(group["portal"] as? Int, 9)
        XCTAssertEqual(group["initiator"] as? Int, 9)
        XCTAssertEqual(try sent("iscsi.targetextent.create") as NSArray, [["target": 9, "extent": 9]] as NSArray)

        // Trying again after a failed last step makes only what is missing.
        DemoServer.sentParams = [:]
        done.isLinked = false
        try await setup.run(&done)
        XCTAssertNil(DemoServer.sentParams["pool.dataset.create"])
        XCTAssertNil(DemoServer.sentParams["iscsi.target.create"])
        XCTAssertNotNil(DemoServer.sentParams["iscsi.targetextent.create"])

        XCTAssertFalse(ISCSISetup(name: "Bad Name", volume: .existing("zvol/tank/a"), portal: 1, initiators: [], startsService: false).isComplete)
    }

    func testISCSIObjectsSendOnlyWhatTheServerTakes() throws {
        let portal = Draft(["listen": .array([.object(["ip": .string("192.0.2.10"), "port": .int(3260)])])])
        XCTAssertEqual(ObjectType.iscsiPortal.prepare(portal), Draft(["listen": .array([.object(["ip": .string("192.0.2.10")])])]))
        let extent = Draft(["type": .string("DISK"), "disk": .string("zvol/tank/a"), "path": .string("zvol/tank/a"), "filesize": .string("0")])
        XCTAssertEqual(ObjectType.iscsiExtent.prepare(extent), Draft(["type": .string("DISK"), "disk": .string("zvol/tank/a")]))
    }

    func testNetworkRatesAreInBits() {
        XCTAssertEqual(NetworkInterface.rate(5_250_000), "42 Mb/s")
        XCTAssertEqual(NetworkInterface.rate(1_250_000_000), "10.0 Gb/s")
        XCTAssertEqual(NetworkInterface.rate(1_000), "8 kb/s")
        XCTAssertEqual(NetworkInterface.rate(0), "0 kb/s")
    }

    func testSizeFieldUnits() {
        XCTAssertEqual(SizeField.unit(for: 2 * 1_099_511_627_776), .tib)
        XCTAssertEqual(SizeField.unit(for: 1536 * 1_073_741_824), .gib)
        XCTAssertEqual(SizeField.bytes("1.5", .gib), 1_610_612_736)
        XCTAssertNil(SizeField.bytes("", .gib))
        XCTAssertNil(SizeField.bytes("-1", .gib))
    }

    @MainActor
    func testCloudCredentialNeedsOnlyWhatTheServiceNeeds() {
        func credential(_ type: String, _ values: [String: JSONValue]) -> Draft {
            var provider = CloudField.blank(type).object ?? [:]
            provider.merge(values) { $1 }
            return Draft(["name": .string("Backup"), "provider": .object(provider)])
        }
        let isValid = ObjectType.cloudCredential.isValid
        XCTAssertFalse(isValid(credential("S3", ["access_key_id": .string("a")])))
        XCTAssertTrue(isValid(credential("S3", ["access_key_id": .string("a"), "secret_access_key": .string("b")])))
        XCTAssertFalse(isValid(credential("SFTP", ["host": .string("nas.example.test")])))
        XCTAssertTrue(isValid(credential("SFTP", ["host": .string("nas.example.test"), "user": .string("alex")])))
        XCTAssertFalse(isValid(credential("FTP", ["host": .string("nas.example.test"), "user": .string("alex"), "port": .null])))
    }

    @MainActor
    func testWidgetSnapshot() async throws {
        let pools = try await TrueNASNetworkManager.shared.fetchPools()
        let alerts = try await TrueNASNetworkManager.shared.fetchAlerts()
        let snapshot = ServerSnapshot(server: "demo-nas", pools: pools, alerts: alerts)
        XCTAssertEqual(snapshot.level, .critical)
        XCTAssertEqual(snapshot.pools.first?.isHealthy, false, "a pool with a problem comes first")
        XCTAssertFalse(snapshot.isStale(at: snapshot.date.addingTimeInterval(60)))
        XCTAssertTrue(snapshot.isStale(at: snapshot.date.addingTimeInterval(ServerSnapshot.staleAfter)))

        let defaults = try XCTUnwrap(UserDefaults(suiteName: "widgetTest"))
        defer { defaults.removePersistentDomain(forName: "widgetTest") }
        XCTAssertNil(ServerSnapshot.load(from: defaults))
        snapshot.save(to: defaults)
        XCTAssertEqual(ServerSnapshot.load(from: defaults), snapshot)
        ServerSnapshot.clear(in: defaults)
        XCTAssertNil(ServerSnapshot.load(from: defaults))

        let sizes: [(HealthWidgetView.Size, String, CGSize)] = [(.small, "Small", CGSize(width: 158, height: 158)), (.medium, "Medium", CGSize(width: 338, height: 158)),
                                                                 (.lockScreen, "Lock", CGSize(width: 160, height: 72))]
        for (size, name, area) in sizes {
            for (state, now) in [("", snapshot.date), ("Old", snapshot.date.addingTimeInterval(ServerSnapshot.staleAfter))] {
                let view = HealthWidgetView(snapshot: snapshot, size: size, now: now).padding(size == .lockScreen ? 0 : 16)
                    .frame(width: area.width, height: area.height).background(.white)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 3
                let shot = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
                shot.name = "Widget\(name)\(state)"
                shot.lifetime = .keepAlways
                add(shot)
            }
        }
    }

    @MainActor
    func testOnlyNewSeriousAlertsAreNotified() {
        func alert(_ id: String, _ level: AlertLevel, dismissed: Bool = false) -> TrueNASAlert {
            TrueNASAlert(id: id, level: level, message: id, source: "", timestamp: Date(), dismissed: dismissed)
        }
        let alerts = [alert("old", .critical), alert("info", .info), alert("warning", .warning), alert("gone", .critical, dismissed: true), alert("new", .critical)]
        XCTAssertEqual(AlertNotifier.fresh(alerts, seen: ["old"]).map(\.id), ["new", "warning"])
        XCTAssertTrue(AlertNotifier.fresh(alerts, seen: Set(alerts.map(\.id))).isEmpty)
    }

    @MainActor
    func testValuesAreShownAsWords() {
        let unit = SettingsViewModel.TemperatureUnit.self
        XCTAssertEqual(unit.celsius.format(34), "34°C")
        XCTAssertEqual(unit.fahrenheit.format(34), "93°F")
        XCTAssertEqual(IPMIView.words("false"), "No")
        XCTAssertEqual(IPMIView.words("ac-failed"), "AC failed")
        XCTAssertEqual(IPMIView.words("on"), "On")

        func link(_ speed: Int?) -> String? {
            NetworkInterface(id: "a", name: "a", type: .physical, linkState: true, ipv4Addresses: [], ipv6Addresses: [], macAddress: "", mtu: 1500, speed: speed, dhcp: false,
                             hasCounters: false, inBytes: 0, outBytes: 0, inBytesPerSec: 0, outBytesPerSec: 0, trafficHistory: []).speedLabel
        }
        XCTAssertEqual(link(100), "100 Mb/s")
        XCTAssertEqual(link(10_000), "10 Gb/s")
        XCTAssertNotNil(link(2500)?.range(of: "^2.5 Gb/s$", options: .regularExpression))
        XCTAssertNil(link(nil))

        func dot(_ state: ServiceState, boot: Bool) -> SwiftUI.Color { SystemService(id: 1, name: "ftp", displayName: "FTP", state: state, startOnBoot: boot).color }
        XCTAssertEqual(dot(.stopped, boot: false), .secondary)
        XCTAssertEqual(dot(.stopped, boot: true), .red)
        XCTAssertEqual(SystemInfo().formattedUptime, "—")
    }
}
