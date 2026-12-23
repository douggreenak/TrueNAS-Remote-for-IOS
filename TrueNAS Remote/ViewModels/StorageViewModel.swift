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
        isLoading = true; errorMessage = nil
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
                    VDEV(id: vdev.id, type: vdev.type, status: vdev.status,
                         disks: vdev.disks.map { enrich($0, from: diskMap, temperatures: temperatures) })
                }
            }

            pools = fetchedPools

            // Build full disk list using disk.details pool map (authoritative).
            disks = fetchedDisks.map { disk in
                let poolName = poolByDisk[disk.id]
                let temp     = temperatures[disk.id].map { Int($0) }
                return Disk(id: disk.id, serial: disk.serial, model: disk.model,
                            size: disk.size, temperature: temp,
                            poolName: poolName,
                            smartStatus: disk.smartStatus,
                            readErrors: disk.readErrors, writeErrors: disk.writeErrors,
                            checksumErrors: disk.checksumErrors, smartResults: disk.smartResults)
            }
            if failures.isComplete { lastLoaded = Date() }
        }
    }

    /// Merge real disk metadata into a topology stub, preserving ZFS error counts.
    private func enrich(_ stub: Disk, from map: [String: Disk],
                        temperatures: [String: Double] = [:]) -> Disk {
        guard let real = map[stub.id] else { return stub }
        let temp = temperatures[stub.id].map { Int($0) } ?? real.temperature ?? stub.temperature
        return Disk(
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
        guard pools.isEmpty else { return }  // already have data, skip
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

    func scrub(pool: StoragePool) async {
        scrubbingPoolIDs.insert(pool.id)
        defer { scrubbingPoolIDs.remove(pool.id) }
        do {
            let job = try await network.scrubPool(name: pool.name)
            try await JobCenter.shared.follow(job, title: "Scrub of \(pool.name)")
            Notices.shared.show("Scrub of \(pool.name) finished")
        }
        catch { errorMessage = error.localizedDescription }
    }

    /// Throws so that the form can show what was wrong and stay open.
    func createSnapshot(dataset: String, name: String, recursive: Bool) async throws {
        isActing = true
        defer { isActing = false }
        try await network.createSnapshot(dataset: dataset, name: name, recursive: recursive)
        Notices.shared.show("Snapshot created")
        await refreshSnapshots(dataset: dataset)
    }

    func deleteSnapshot(_ snap: Snapshot) async {
        isActing = true
        defer { isActing = false }
        do {
            try await network.deleteSnapshot(id: snap.id)
            Notices.shared.show("Snapshot deleted")
            snapshots.removeAll { $0.id == snap.id }
        } catch { errorMessage = error.localizedDescription }
    }

    func rollbackSnapshot(_ snap: Snapshot) async {
        isActing = true
        defer { isActing = false }
        do {
            try await network.rollbackSnapshot(id: snap.id)
            Notices.shared.show("Rolled back to \(snap.name)")
        }
        catch { errorMessage = error.localizedDescription }
    }

}
