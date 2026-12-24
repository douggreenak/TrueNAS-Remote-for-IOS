import Foundation
import Observation

@Observable
class DataProtectionViewModel {
    var snapshotTasks  : [SnapshotTask]   = []
    var replication    : [ReplicationTask] = []
    var cloudSync      : [CloudSyncTask]  = []
    var rsyncTasks     : [RsyncTask]      = []
    var scrubTasks     : [ScrubTask]      = []
    var isLoading      = false
    var errorMessage   : String?
    var failures = LoadFailures()
    /// IDs of tasks whose "Run Now" is in-flight — play button shows spinner while present.
    var runningIDs: Set<Int> = []

    @ObservationIgnored private let network = TrueNASNetworkManager.shared
    /// Timestamp of last successful refresh — skips re-fetch if < 60 s old.
    @ObservationIgnored private var lastLoaded: Date?

    /// Full refresh: snapshot tasks, replication, cloud sync, rsync, scrub schedules.
    /// Skips the network fetch if data is fresh (< 60 s) unless `force` is `true`.
    func refresh(force: Bool = false) async {
        if !force,
           let last = lastLoaded,
           Date().timeIntervalSince(last) < 60 { return }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        async let sn = attempt { try await network.fetchSnapshotTasks() }
        async let rp = attempt { try await network.fetchReplicationTasks() }
        async let cs = attempt { try await network.fetchCloudSyncTasks() }
        async let rs = attempt { try await network.fetchRsyncTasks() }
        async let sc = attempt { try await network.fetchScrubTasks() }
        if let value = failures.value("snapshot tasks", await sn) { snapshotTasks = value }
        if let value = failures.value("replication", await rp) { replication = value }
        if let value = failures.value("cloud sync", await cs) { cloudSync = value }
        if let value = failures.value("rsync tasks", await rs) { rsyncTasks = value }
        if let value = failures.value("scrub schedules", await sc) { scrubTasks = value }
        if failures.isComplete { lastLoaded = Date() }
    }

    /// Clears the staleness timestamp so the next tab visit re-fetches from the server.
    func invalidateCache() { lastLoaded = nil }

    /// Throws so that the form can show what was wrong and stay open.
    func saveScrub(id: Int?, _ data: [String: Any]) async throws {
        try await network.saveScrub(id: id, JSONSerialization.data(withJSONObject: data))
        Notices.shared.show(id == nil ? "Schedule created" : "Changes saved")
        await refresh(force: true)
    }

    func deleteScrub(_ task: ScrubTask) async {
        do {
            try await network.deleteScrub(id: task.id)
            Notices.shared.show("Schedule deleted")
            await refresh(force: true)
        } catch { errorMessage = error.localizedDescription }
    }

    func runSnapshotTask(_ task: SnapshotTask) async {
        runningIDs.insert(task.id)
        defer { runningIDs.remove(task.id) }
        do {
            try await network.runSnapshotTask(id: task.id)
            Notices.shared.show("Snapshot task started for \(task.dataset)")
        }
        catch { errorMessage = error.localizedDescription }
    }

    func runReplication(_ task: ReplicationTask) async {
        runningIDs.insert(task.id)
        defer { runningIDs.remove(task.id) }
        do {
            let job = try await network.runReplicationTask(id: task.id)
            try await JobCenter.shared.follow(job, title: "Replication \(task.name)")
            Notices.shared.show("Replication \(task.name) finished")
            await refresh(force: true)
        }
        catch { errorMessage = error.localizedDescription }
    }

    func runCloudSync(_ task: CloudSyncTask) async {
        runningIDs.insert(task.id)
        defer { runningIDs.remove(task.id) }
        do {
            let job = try await network.runCloudSyncTask(id: task.id)
            try await JobCenter.shared.follow(job, title: "Cloud sync \(task.description)")
            Notices.shared.show("Cloud sync \(task.description) finished")
            await refresh(force: true)
        }
        catch { errorMessage = error.localizedDescription }
    }

    /// Goes through the motions without changing anything.
    func testCloudSync(_ task: CloudSyncTask) async {
        runningIDs.insert(task.id)
        defer { runningIDs.remove(task.id) }
        do {
            let job = try await network.runCloudSyncTask(id: task.id, isTest: true)
            try await JobCenter.shared.follow(job, title: "Test of \(task.description)")
            Notices.shared.show("Test of \(task.description) finished without errors")
        } catch { errorMessage = error.localizedDescription }
    }

    func abortCloudSync(_ task: CloudSyncTask) async {
        do {
            try await network.abortCloudSyncTask(id: task.id)
            Notices.shared.show("Sync aborted")
            await refresh(force: true)
        } catch { errorMessage = error.localizedDescription }
    }

    func runRsync(_ task: RsyncTask) async {
        runningIDs.insert(task.id)
        defer { runningIDs.remove(task.id) }
        do {
            let job = try await network.runRsyncTask(id: task.id)
            try await JobCenter.shared.follow(job, title: "Rsync \(task.path)")
            Notices.shared.show("Rsync \(task.path) finished")
            await refresh(force: true)
        }
        catch { errorMessage = error.localizedDescription }
    }

}
