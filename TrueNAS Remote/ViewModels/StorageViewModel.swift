import Foundation
import Observation

@Observable
class StorageViewModel {
    var pools        : [StoragePool] = []
    var disks        : [Disk]        = []
    var datasets     : [Dataset]     = []
    var snapshots    : [Snapshot]    = []
    var selectedPool : StoragePool?
    var isLoading          = false
    var isLoadingDatasets  = false   // true while refreshDatasets() is fetching
    var isLoadingSnapshots = false   // true while refreshSnapshots() is fetching
    var isActing           = false   // true during createSnapshot/deleteSnapshot/rollback
    var errorMessage       : String?
    var failures = LoadFailures()

    /// Pool IDs whose scrub is currently in-flight — PoolDetailView shows spinner.
    var scrubbingPoolIDs    : Set<Int>    = []

    /// Convenience for toolbar spinners: any background work in progress.
    var isBusy: Bool {
        isLoading || isLoadingDatasets || isLoadingSnapshots || isActing
        || !scrubbingPoolIDs.isEmpty
    }

    @ObservationIgnored private let network = TrueNASNetworkManager.shared
    /// Timestamp of last successful full refresh (pools + disks).
    @ObservationIgnored private var lastLoaded: Date?
    /// Timestamp of last successful dataset fetch — used to skip redundant tab-switch fetches.
    @ObservationIgnored private var datasetsLastLoaded: Date?

    /// Full refresh: pools, disks, temperatures, pool map.
    /// Skips the network call if data is already fresh (< 30 s old) unless `force` is `true`.
    /// Pull-to-refresh actions should always pass `force: true`.
    func refresh(force: Bool = false) async {
        if !force,
           let last = lastLoaded,
           Date().timeIntervalSince(last) < 30 { return }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        // Fetch pools, raw disk list, temperatures, and pool map in parallel.
        // disk.details gives the authoritative pool-per-disk mapping including
        // the boot-pool (sda/sdf) and single-disk VDEVs that pool.query misses.
        async let p    = attempt { try await network.fetchPools() }
        async let d    = attempt { try await network.fetchDisks() }
        async let t    = attempt { try await network.fetchDiskTemperatures() }
        async let pmap = attempt { try await network.fetchDiskPoolMap() }

        let loadedPools  = failures.value("pools", await p)
        let loadedDisks  = failures.value("disks", await d)
        let temperatures = failures.value("disk temperatures", await t) ?? [:]
        let poolByDisk   = failures.value("disk pool membership", await pmap) ?? [:]

        do {
            var fetchedPools = loadedPools ?? pools
            let fetchedDisks = loadedDisks ?? disks

            // Enrich each pool's disk stubs with real metadata + temperatures.
            let diskMap = Dictionary(uniqueKeysWithValues: fetchedDisks.map { ($0.id, $0) })

            for i in fetchedPools.indices {
                fetchedPools[i].disks = fetchedPools[i].disks.map { stub in
                    enrich(stub, from: diskMap, temperatures: temperatures)
                }
                fetchedPools[i].vdevs = fetchedPools[i].vdevs.map { vdev in
                    var full = vdev
                    full.disks = vdev.disks.map { enrich($0, from: diskMap, temperatures: temperatures) }
                    return full
                }
            }

            pools = fetchedPools

            // Build full disk list using disk.details pool map (authoritative).
            disks = fetchedDisks.map { disk in
                let poolName = poolByDisk[disk.id]
                let temp     = temperatures[disk.id].map { Int($0) }
                var full = Disk(id: disk.id, serial: disk.serial, model: disk.model,
                            size: disk.size, temperature: temp,
                            poolName: poolName,
                            smartStatus: disk.smartStatus,
                            readErrors: disk.readErrors, writeErrors: disk.writeErrors,
                            checksumErrors: disk.checksumErrors, smartResults: disk.smartResults)
                full.settings = disk.settings
                return full
            }
            if failures.isComplete { lastLoaded = Date() }
        }
    }

    /// Merge real disk metadata into a topology stub, preserving ZFS error counts.
    private func enrich(_ stub: Disk, from map: [String: Disk],
                        temperatures: [String: Double] = [:]) -> Disk {
        guard let real = map[stub.id] else { return stub }
        let temp = temperatures[stub.id].map { Int($0) } ?? real.temperature ?? stub.temperature
        var full = Disk(
            id:             stub.id,
            serial:         real.serial,
            model:          real.model,
            size:           real.size > 0 ? real.size : stub.size,
            temperature:    temp,
            poolName:       stub.poolName ?? real.poolName,
            smartStatus:    real.smartStatus,
            readErrors:     stub.readErrors,    // keep ZFS topology error counts
            writeErrors:    stub.writeErrors,
            checksumErrors: stub.checksumErrors,
            smartResults:   real.smartResults
        )
        full.settings = real.settings
        full.member = stub.member
        return full
    }

    /// Clears all staleness timestamps so the next tab visit re-fetches from the server.
    /// Called when the active server is switched.
    func invalidateCache() {
        lastLoaded         = nil
        datasetsLastLoaded = nil
    }

    /// Lightweight refresh — fetches only pools (skips disks/temperatures).
    /// Used by the Dashboard pool-health section so it can show pool status
    /// without triggering the full disk + temperature fetch.
    func refreshPoolsOnly() async {
        if let value = failures.value("pools", await attempt { try await network.fetchPools() }) {
            pools = value
        }
    }

    /// Fetches datasets. Skips the network call if data was loaded within the last
    /// 30 seconds to avoid redundant fetches on repeated Datasets tab visits.
    /// Pass `force: true` (e.g. from pull-to-refresh) to bypass the staleness check.
    func refreshDatasets(pool: String? = nil, force: Bool = false) async {
        if !force,
           !datasets.isEmpty,
           let last = datasetsLastLoaded,
           Date().timeIntervalSince(last) < 30 { return }
        isLoadingDatasets = true
        defer { isLoadingDatasets = false }
        if let value = failures.value("datasets", await attempt { try await network.fetchDatasets(pool: pool) }) {
            datasets = value
            datasetsLastLoaded = Date()
        }
    }

    func refreshSnapshots(dataset: String) async {
        isLoadingSnapshots = true
        defer { isLoadingSnapshots = false }
        do { snapshots = try await network.fetchSnapshots(dataset: dataset) }
        catch { errorMessage = error.localizedDescription }
    }

    /// Starts or resumes a scrub, and returns once it finishes, is paused or is stopped.
    func scrub(pool: StoragePool) async {
        scrubbingPoolIDs.insert(pool.id)
        defer { scrubbingPoolIDs.remove(pool.id) }
        do {
            let job = try await network.scrubPool(name: pool.name)
            try await JobCenter.shared.follow(job, title: "Scrub of \(pool.name)")
            await refreshScans()
            // The job also succeeds when the scrub was paused or stopped.
            if pools.first(where: { $0.id == pool.id })?.scan?.state == "FINISHED" {
                Notices.shared.show("Scrub of \(pool.name) finished")
            }
        }
        catch { errorMessage = error.localizedDescription }
    }

    func pauseScrub(of pool: StoragePool) async { await control("PAUSE", pool, "Scrub paused") }
    func stopScrub(of pool: StoragePool) async { await control("STOP", pool, "Scrub stopped") }

    private func control(_ action: String, _ pool: StoragePool, _ done: String) async {
        await act(done) {
            let job = try await network.scrubPool(name: pool.name, action: action)
            try await JobCenter.shared.follow(job, title: "\(action.capitalized) scrub of \(pool.name)")
        }
        await refreshScans()
    }

    /// Only the scrub and resilver progress; the rest keeps its disk details.
    func refreshScans() async {
        guard let fresh = try? await network.fetchPools() else { return }
        for pool in fresh {
            guard let i = pools.firstIndex(where: { $0.id == pool.id }) else { continue }
            pools[i].scan = pool.scan
            pools[i].lastScrub = pool.lastScrub
            pools[i].lastScrubStatus = pool.lastScrubStatus
        }
    }

    // MARK: - Pools

    func changeDisk(_ done: String, _ change: (TrueNASNetworkManager) async throws -> Void) async {
        await act(done) { try await change(network) }
        await refresh(force: true)
    }

    /// For jobs that may last hours. The page stays usable, and the jobs list shows progress.
    func runInBackground(_ title: String, done: String, _ start: @escaping (TrueNASNetworkManager) async throws -> Int) {
        Task {
            do {
                let job = try await start(network)
                // iOS drops an alert raised while the form is still closing.
                try? await Task.sleep(for: .seconds(1))
                try await JobCenter.shared.follow(job, title: title)
                Notices.shared.show(done)
            } catch { errorMessage = error.localizedDescription }
            await refresh(force: true)
        }
    }

    // MARK: - Disks

    func updateDisk(_ old: DiskSettings, to new: DiskSettings) async throws {
        try await network.updateDisk(identifier: old.identifier, new.changes(from: old))
        Notices.shared.show("Changes saved")
        await refresh(force: true)
    }

    private func requireUnused(_ disk: Disk) async throws {
        guard try await network.isDiskUnused(disk.id) else {
            throw NetworkError.rpcError(-32001, "\(disk.id) belongs to a pool, so it was not wiped.")
        }
    }

    func resetDrive(_ disk: Disk, psid: String) async throws {
        try await requireUnused(disk)
        try await network.resetDrive(name: disk.id, psid: psid)
        Notices.shared.show("\(disk.id) was reset")
        await refresh(force: true)
    }

    func setTier(_ dataset: Dataset, _ kind: DatasetTier.Kind, moveExisting: Bool) async throws {
        try await network.setTier(dataset: dataset.id, kind, moveExisting: moveExisting)
        Notices.shared.show(moveExisting ? "Moving the data to the \(kind.title) tier" : "New data goes to the \(kind.title) tier")
        await refreshDatasets(force: true)
    }

    func cancelTierMove(_ id: String) async {
        await act("Move stopped") { try await network.cancelTierMove(id) }
        await refreshDatasets(force: true)
    }

    /// Asks the server afresh first, since a disk may have joined a pool since the list loaded.
    /// Returns the job.
    func startWipe(_ disk: Disk, mode: WipeMode) async throws -> Int {
        try await requireUnused(disk)
        return try await network.wipeDisk(name: disk.id, mode: mode)
    }

    /// Throws so that the form can show what was wrong and stay open.
    func createSnapshot(dataset: String, name: String, recursive: Bool) async throws {
        isActing = true
        defer { isActing = false }
        try await network.createSnapshot(dataset: dataset, name: name, recursive: recursive)
        Notices.shared.show("Snapshot created")
        await refreshSnapshots(dataset: dataset)
    }

    /// Runs an action, then says that it worked or why it did not.
    @discardableResult
    func act(_ done: String, _ operation: () async throws -> Void) async -> Bool {
        isActing = true
        defer { isActing = false }
        do {
            try await operation()
            Notices.shared.show(done)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Continues past failures, then reports them together.
    func deleteSnapshots(_ snaps: [Snapshot]) async {
        isActing = true
        defer { isActing = false }
        var problems: [String] = []
        for snap in snaps {
            do {
                try await network.deleteSnapshot(id: snap.id)
                snapshots.removeAll { $0.id == snap.id }
            } catch { problems.append("\(snap.name): \(error.localizedDescription)") }
        }
        let deleted = snaps.count - problems.count
        if deleted > 0 { Notices.shared.show(deleted == 1 ? "Snapshot deleted" : "\(deleted) snapshots deleted") }
        if !problems.isEmpty { errorMessage = problems.joined(separator: "\n") }
        await refreshDatasets(force: true)   // for the snapshot count
    }

    /// Snapshots that must be destroyed to roll back to `snap`.
    func snapshots(newerThan snap: Snapshot) -> [Snapshot] {
        snapshots.filter { $0.dataset == snap.dataset && $0.id != snap.id && $0.created >= snap.created }
    }

    func rollbackSnapshot(_ snap: Snapshot, destroyingNewer: Bool) async {
        await act("Rolled back to \(snap.name)") {
            try await network.rollbackSnapshot(id: snap.id, destroyingNewer: destroyingNewer)
        }
        await refreshSnapshots(dataset: snap.dataset)
    }

    func setHold(_ held: Bool, on snap: Snapshot) async {
        await act(held ? "Snapshot on hold" : "Hold released") {
            try await network.setHold(held, onSnapshot: snap.id)
        }
        await refreshSnapshots(dataset: snap.dataset)
    }

    func cloneSnapshot(_ snap: Snapshot, to dataset: String) async throws {
        try await network.cloneSnapshot(id: snap.id, to: dataset)
        Notices.shared.show("Created \(dataset)")
        await refreshDatasets(force: true)
    }

    func renameSnapshot(_ snap: Snapshot, to name: String) async throws {
        try await network.renameSnapshot(id: snap.id, newID: "\(snap.dataset)@\(name)")
        Notices.shared.show("Snapshot renamed")
        await refreshSnapshots(dataset: snap.dataset)
    }

    // MARK: - Datasets

    func dataset(id: String) -> Dataset? {
        func find(_ list: [Dataset]) -> Dataset? {
            for item in list {
                if item.id == id { return item }
                if let found = find(item.children) { return found }
            }
            return nil
        }
        return find(datasets)
    }

    func createDataset(_ data: [String: Any]) async throws {
        try await network.createDataset(params: JSONSerialization.data(withJSONObject: [data]))
        Notices.shared.show("Dataset created")
        await refreshDatasets(force: true)
    }

    func updateDataset(_ id: String, _ data: [String: Any]) async throws {
        try await network.updateDataset(params: JSONSerialization.data(withJSONObject: [id, data] as [Any]))
        Notices.shared.show("Changes saved")
        await refreshDatasets(force: true)
    }

    /// What deleting a dataset would take with it. Says so when that cannot be found out.
    func deletionEffects(of dataset: Dataset) async -> [String] {
        func count(_ list: [Dataset]) -> (names: [String], snapshots: Int) {
            list.reduce(into: ([], 0)) { total, item in
                let inner = count(item.children)
                total.0 += [item.id] + inner.names
                total.1 += item.snapshotCount + inner.snapshots
            }
        }
        let children = count(dataset.children)
        let snapshots = dataset.snapshotCount + children.snapshots
        var effects = ["All data in \(dataset.id) is destroyed."]
        if !children.names.isEmpty {
            effects.append("Also destroyed: \(children.names.joined(separator: ", "))")
        }
        if snapshots > 0 { effects.append("\(snapshots) snapshot\(snapshots == 1 ? " is" : "s are") destroyed.") }
        switch await attempt({ try await network.datasetAttachments(id: dataset.id) }) {
        case .success(let uses):
            effects += uses.isEmpty ? ["No shares or tasks use it."] : ["These are removed too:"] + uses
        case .failure(let error):
            effects.append("The shares and tasks that use it could not be listed (\(error.localizedDescription)). They are removed too.")
        }
        return effects
    }

    func deleteDataset(_ dataset: Dataset) async -> Bool {
        let done = await act("\(dataset.name) deleted") {
            try await network.deleteDataset(id: dataset.id,
                                            recursive: !dataset.children.isEmpty || dataset.snapshotCount > 0)
        }
        if done { await refreshDatasets(force: true) }
        return done
    }

    // MARK: - Encryption

    /// What locking would interrupt.
    func lockEffects(of dataset: Dataset) async -> [String] {
        var effects = ["Files in \(dataset.id) cannot be read until it is unlocked with its passphrase."]
        switch await attempt({ try await network.datasetAttachments(id: dataset.id) }) {
        case .success(let uses):
            if !uses.isEmpty { effects += ["These stop working until then:"] + uses }
        case .failure(let error):
            effects.append("The shares and tasks that use it could not be listed (\(error.localizedDescription)). They stop working until then.")
        }
        return effects
    }

    func lock(_ dataset: Dataset) async {
        await act("\(dataset.name) locked") {
            let job = try await network.lockDataset(id: dataset.id, force: false)
            try await JobCenter.shared.follow(job, title: "Lock \(dataset.name)")
        }
        await refreshDatasets(force: true)
    }

    /// Throws unless `dataset` itself was unlocked. Datasets inside it that stay locked are only mentioned.
    func unlock(_ dataset: Dataset, with secret: DatasetSecret?, recursive: Bool, force: Bool) async throws {
        nonisolated struct Outcome: Decodable, Sendable {
            struct Problem: Decodable, Sendable { let error: String? }
            let unlocked: [String]
            let failed: [String: Problem]
        }
        let job = try await network.unlockDataset(id: dataset.id, secret: secret, recursive: recursive, force: force)
        try await JobCenter.shared.follow(job, title: "Unlock \(dataset.name)")
        // The job succeeds even when the key was wrong.
        let outcome = try await network.jobResult(job, as: Outcome.self)
        if let problem = outcome.failed[dataset.id] {
            throw NetworkError.rpcError(-32001, problem.error == "Invalid Key"
                ? "That is not the right \(dataset.usesPassphrase ? "passphrase" : "key")." : problem.error ?? "It could not be unlocked.")
        }
        let others = outcome.failed.count
        Notices.shared.show(others == 0 ? "\(dataset.name) unlocked"
                            : "\(dataset.name) unlocked; \(others) inside it stayed locked")
        await refreshDatasets(force: true)
    }

    func changeKey(of dataset: Dataset, to secret: DatasetSecret) async throws {
        let job = try await network.changeKey(dataset: dataset.id, to: secret)
        try await JobCenter.shared.follow(job, title: "Change key of \(dataset.name)")
        Notices.shared.show("Encryption changed")
        await refreshDatasets(force: true)
    }

    func inheritEncryption(_ dataset: Dataset) async {
        await act("Now uses the key above it") { try await network.inheritEncryption(dataset: dataset.id) }
        await refreshDatasets(force: true)
    }

    func exportKey(of dataset: Dataset) async throws -> String {
        let job = try await network.exportKey(dataset: dataset.id)
        try await JobCenter.shared.follow(job, title: "Export key of \(dataset.name)")
        guard let key = try await network.jobResult(job, as: String?.self) else {
            throw NetworkError.rpcError(-32001, "The server has no key stored for this dataset.")
        }
        return key
    }
}
