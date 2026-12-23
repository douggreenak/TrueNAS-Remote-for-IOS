import Foundation

/// A disk that no imported pool uses.
nonisolated struct UnusedDisk: Decodable, Identifiable, Hashable, Sendable {
    let name: String
    let identifier: String
    let size: Int64?
    let model: String?
    let serial: String?
    /// A pool that was exported and still has its data on this disk.
    let exportedZpool: String?

    var id: String { name }
    var title: String {
        let size = size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .decimal) }
        return [name, size].compactMap { $0 }.joined(separator: ", ")
    }
}

nonisolated struct ImportablePool: Decodable, Identifiable, Sendable {
    let name: String
    let guid: String
    let status: String
    let hostname: String?
    var id: String { guid }
}

/// Everything here named as a job returns the job's ID.
extension TrueNASNetworkManager {
    func fetchUnusedDisks() async throws -> [UnusedDisk] {
        struct Details: Decodable { let unused: [UnusedDisk] }
        let params = try JSONSerialization.data(withJSONObject: [["type": "UNUSED", "join_partitions": false] as [String: Any]])
        return try await call(method: "disk.details", params: params, as: Details.self).unused
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Disks of a pool. They go by their ZFS GUID, which a missing disk still has.

    func offlineDisk(pool: Int, guid: String) async throws { try await send("pool.offline", [pool, ["label": guid]]) }
    func onlineDisk(pool: Int, guid: String) async throws { try await send("pool.online", [pool, ["label": guid]]) }
    func detachDisk(pool: Int, guid: String) async throws { try await send("pool.detach", [pool, ["label": guid]]) }

    /// A job. `force` erases what is on the new disk.
    func replaceDisk(pool: Int, guid: String, with disk: UnusedDisk, force: Bool) async throws -> Int {
        try await start("pool.replace", [pool, ["label": guid, "disk": disk.identifier, "force": force] as [String: Any]])
    }

    // MARK: - VDEVs

    /// A job. Unlike `replaceDisk` this takes the device name. For RAIDZ it lasts until the expansion is done.
    func attachDisk(pool: Int, vdev: String, disk: UnusedDisk) async throws -> Int {
        try await start("pool.attach", [pool, ["target_vdev": vdev, "new_disk": disk.name]])
    }

    /// A job. Moves data off the VDEV if needed, then wipes its disks.
    func removeVDEV(pool: Int, guid: String) async throws -> Int {
        try await start("pool.remove", [pool, ["label": guid]])
    }

    // MARK: - Pools

    func isPoolUpgraded(id: Int) async throws -> Bool {
        try await call(method: "pool.is_upgraded", params: JSONSerialization.data(withJSONObject: [id]), as: Bool.self)
    }

    func upgradePool(id: Int) async throws { try await send("pool.upgrade", [id]) }

    /// A job. Uses the extra space after every disk of a VDEV was replaced by a larger one.
    func expandPool(id: Int) async throws -> Int { try await start("pool.expand", [id]) }

    /// A job. For a pool that is offline because its disks were locked or missing when the server started.
    func reimportPool(id: Int) async throws -> Int { try await start("pool.reimport", [id]) }

    /// A job. Loads the deduplication and block cloning tables into memory.
    func prefetchPool(name: String) async throws -> Int { try await start("pool.prefetch", [name]) }

    func validatePoolName(_ name: String) async throws { try await send("pool.validate_name", [name]) }

    /// A job. `topology` is `PoolLayout.parameters` as JSON.
    func createPool(name: String, topology: Data, secret: DatasetSecret?) async throws -> Int {
        var data: [String: Any] = ["name": name, "topology": try JSONSerialization.jsonObject(with: topology)]
        if let secret {
            data["encryption"] = true
            data["encryption_options"] = secret.parameters
        }
        return try await start("pool.create", [data])
    }

    /// A job. `topology` holds only what is new.
    func addToPool(id: Int, topology: Data) async throws -> Int {
        try await start("pool.update", [id, ["topology": try JSONSerialization.jsonObject(with: topology)]])
    }

    /// A job.
    func setAutotrim(pool: Int, on: Bool) async throws -> Int {
        try await start("pool.update", [pool, ["autotrim": on ? "ON" : "OFF"]])
    }

    /// Shares, tasks and services that use a pool, one line each.
    func poolAttachments(id: Int) async throws -> [String] {
        struct Raw: Decodable { let type: String; let attachments: [String] }
        return try await call(method: "pool.attachments", params: JSONSerialization.data(withJSONObject: [id]), as: [Raw].self)
            .map { "\($0.type): \($0.attachments.joined(separator: ", "))" }
    }

    /// Names of programs with files open on a pool.
    func poolProcesses(id: Int) async throws -> [String] {
        struct Raw: Decodable { let name: String; let service: String? }
        let all = try await call(method: "pool.processes", params: JSONSerialization.data(withJSONObject: [id]), as: [Raw].self)
        return Set(all.map { $0.service ?? $0.name }).sorted()
    }

    /// A job.
    func exportPool(id: Int, destroy: Bool, deleteConfiguration: Bool, restartServices: Bool) async throws -> Int {
        try await start("pool.export", [id, ["destroy": destroy, "cascade": deleteConfiguration, "restart_services": restartServices]])
    }

    /// A job; `jobResult` gives `[ImportablePool]`.
    func findImportablePools() async throws -> Int { try await start("pool.import_find", []) }

    /// A job.
    func importPool(guid: String) async throws -> Int { try await start("pool.import_pool", [["guid": guid]]) }
}
