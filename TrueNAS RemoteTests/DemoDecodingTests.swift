import XCTest
@testable import TrueNAS_Remote

/// Runs every read through the real decoders using DemoServer's server-shaped JSON.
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
        counts.append(try await network.fetchStaticRoutes().count)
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
        counts.append(try await network.fetchApps().count)
        counts.append(try await network.fetchUsers().count)
        counts.append(try await network.fetchGroups().count)
        counts.append(try await network.fetchCertificates().count)
        counts.append(try await network.fetchAuditLog().count)
        counts.append(try await network.fetchReporting(graph: .cpu).count)
        XCTAssertFalse(counts.contains(0), "A decoder returned nothing: \(counts)")
        _ = try await network.fetchNetworkConfig()
    }

    func testSnakeCaseFieldsAreDecoded() async throws {
        let tasks = try await network.fetchSnapshotTasks()
        XCTAssertEqual(tasks.first?.lifetime, "30 day")
        let replication = try await network.fetchReplicationTasks()
        XCTAssertEqual(replication.first?.sourcePath, "tank/media")
        let datasets = try await network.fetchDatasets()
        XCTAssertEqual(datasets.first?.snapshotCount, 3)
    }

    func testErrorScenarioThrows() async {
        UserDefaults.standard.set("error", forKey: "demoScenario")
        do {
            _ = try await network.fetchPools()
            XCTFail("Expected an error")
        } catch {}
    }
}
