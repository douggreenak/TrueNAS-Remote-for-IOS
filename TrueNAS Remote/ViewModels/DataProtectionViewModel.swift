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
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        do {
            async let sn = network.fetchSnapshotTasks()
            async let rp = network.fetchReplicationTasks()
            async let cs = network.fetchCloudSyncTasks()
            async let rs = network.fetchRsyncTasks()
            async let sc = network.fetchScrubTasks()
            snapshotTasks = try await sn
            replication   = try await rp
            cloudSync     = try await cs
            rsyncTasks    = try await rs
            scrubTasks    = try await sc
            lastLoaded = Date()
        } catch { errorMessage = error.localizedDescription }
    }

    /// Clears the staleness timestamp so the next tab visit re-fetches from the server.
    func invalidateCache() { lastLoaded = nil }

    func runSnapshotTask(_ task: SnapshotTask) async {
        runningIDs.insert(task.id)
        defer { runningIDs.remove(task.id) }
        do { try await network.runSnapshotTask(id: task.id) }
        catch { errorMessage = error.localizedDescription }
    }

    func runReplication(_ task: ReplicationTask) async {
        runningIDs.insert(task.id)
        defer { runningIDs.remove(task.id) }
        do {
            let job = try await network.runReplicationTask(id: task.id)
            try await JobCenter.shared.follow(job, title: "Replication \(task.name)")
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
            await refresh(force: true)
        }
        catch { errorMessage = error.localizedDescription }
    }

    func abortCloudSync(_ task: CloudSyncTask) async {
        do {
            try await network.abortCloudSyncTask(id: task.id)
            await refresh(force: true)
        } catch { errorMessage = error.localizedDescription }
    }

    func runRsync(_ task: RsyncTask) async {
        runningIDs.insert(task.id)
        defer { runningIDs.remove(task.id) }
        do {
            let job = try await network.runRsyncTask(id: task.id)
            try await JobCenter.shared.follow(job, title: "Rsync \(task.path)")
            await refresh(force: true)
        }
        catch { errorMessage = error.localizedDescription }
    }

}
