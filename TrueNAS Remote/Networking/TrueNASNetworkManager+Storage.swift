import Foundation

extension TrueNASNetworkManager {

    // MARK: - Pools
    func fetchPools() async throws -> [StoragePool] {
        struct DiskNode: Decodable {
            let disk: String?
            let name: String?
            let status: String?
            let stats: Stats?
            let guid: String?
            /// What the server remembers of a disk that is gone.
            let unavailDisk: Missing?
            /// While a disk is being replaced, both are inside one node.
            let children: [DiskNode]?
            struct Missing: Decodable { let serial: String? }
            struct Stats: Decodable {
                let readErrors: Int?
                let writeErrors: Int?
                let checksumErrors: Int?
            }
        }
        struct VDEVNode: Decodable {
            let name: String?
            let type: String?
            let status: String?
            let children: [DiskNode]?
            // For DISK-type VDEVs (single disk), these fields live on the VDEV node itself
            let disk: String?
            let stats: DiskNode.Stats?
            let guid: String?
            let unavailDisk: DiskNode.Missing?
        }
        struct Autotrim: Decodable { let value: String? }
        struct Topology: Decodable {
            let data: [VDEVNode]?
            let cache: [VDEVNode]?
            let log: [VDEVNode]?
            let spare: [VDEVNode]?
            let special: [VDEVNode]?
            let dedup: [VDEVNode]?
        }
        struct BSONDate: Decodable {
            let date: Date?
            private enum CodingKeys: String, CodingKey { case dollarDate = "$date" }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                if let ms = try c.decodeIfPresent(Int64.self, forKey: .dollarDate) {
                    date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
                } else { date = nil }
            }
        }
        struct Raw: Decodable {
            let id: Int; let name: String; let status: String
            let size: Int64?; let allocated: Int64?; let free: Int64?
            let scan: PoolScan?; let topology: Topology?; let autotrim: Autotrim?
        }

        let raws = try await call(method: "pool.query", as: [Raw].self)
        return raws.map { r in
            var allVdevs: [VDEV] = []
            var allDisks: [Disk] = []

            /// A device name may since have gone to another disk, so a missing one goes by its serial.
            func diskName(_ disk: String?, _ name: String?, _ guid: String?, _ missing: DiskNode.Missing?) -> String? {
                disk ?? (missing?.serial ?? guid.map { String($0.suffix(6)) }).map { "Missing \($0)" } ?? name
            }

            func toDisks(_ nodes: [DiskNode]?) -> [Disk] {
                (nodes ?? []).flatMap { n -> [Disk] in
                    if let inner = n.children, !inner.isEmpty { return toDisks(inner) }
                    guard let d = diskName(n.disk, n.name, n.guid, n.unavailDisk) else { return [] }
                    var disk = Disk(id: d, serial: "—", model: "—", size: 0,
                                temperature: nil, poolName: r.name,
                                smartStatus: .unknown,
                                readErrors:     n.stats?.readErrors     ?? 0,
                                writeErrors:    n.stats?.writeErrors    ?? 0,
                                checksumErrors: n.stats?.checksumErrors ?? 0,
                                smartResults: [])
                    disk.member = n.guid.map { PoolMember(guid: $0, status: PoolStatus(rawValue: n.status ?? "") ?? .unknown) }
                    return [disk]
                }
            }

            func processVDEVs(_ nodes: [VDEVNode]?, type: VDEVType) {
                for (i, v) in (nodes ?? []).enumerated() {
                    let disks: [Disk]
                    if let children = v.children, !children.isEmpty {
                        // Multi-disk VDEV (MIRROR, RAIDZ, etc.) — disks are in children
                        disks = toDisks(children)
                    } else if let name = diskName(v.disk, v.name, v.guid, v.unavailDisk) {
                        // Single-disk VDEV — the VDEV node itself carries disk + stats
                        var disk = Disk(id: name, serial: "—", model: "—", size: 0,
                                      temperature: nil, poolName: r.name,
                                      smartStatus: .unknown,
                                      readErrors:     v.stats?.readErrors     ?? 0,
                                      writeErrors:    v.stats?.writeErrors    ?? 0,
                                      checksumErrors: v.stats?.checksumErrors ?? 0,
                                      smartResults: [])
                        disk.member = v.guid.map { PoolMember(guid: $0, status: PoolStatus(rawValue: v.status ?? "") ?? .unknown) }
                        disks = [disk]
                    } else {
                        disks = []
                    }
                    let vdev  = VDEV(id: "\(r.id)-\(type.rawValue)-\(i)",
                                     type: type,
                                     status: PoolStatus(rawValue: v.status ?? "ONLINE") ?? .online,
                                     disks: disks, guid: v.guid, layout: v.type)
                    allVdevs.append(vdev)
                    allDisks.append(contentsOf: disks)
                }
            }

            processVDEVs(r.topology?.data,    type: .data)
            processVDEVs(r.topology?.cache,   type: .cache)
            processVDEVs(r.topology?.log,     type: .log)
            processVDEVs(r.topology?.spare,   type: .spare)
            processVDEVs(r.topology?.special, type: .special)
            processVDEVs(r.topology?.dedup,   type: .dedup)

            return StoragePool(
                id: r.id, name: r.name,
                status: PoolStatus(rawValue: r.status) ?? .unknown,
                usedBytes:  r.allocated ?? 0,
                totalBytes: r.size ?? 0,
                freeBytes:  r.free ?? 0,
                vdevs:  allVdevs,
                disks:  allDisks,
                readErrors:     allDisks.reduce(0) { $0 + $1.readErrors },
                writeErrors:    allDisks.reduce(0) { $0 + $1.writeErrors },
                checksumErrors: allDisks.reduce(0) { $0 + $1.checksumErrors },
                lastScrub:       r.scan?.endTime?.date,
                lastScrubStatus: r.scan?.state,
                scan: r.scan,
                autotrim: r.autotrim?.value.map { $0.uppercased() == "ON" }
            )
        }
    }

    /// Uses pool.scrub.scrub because the job behind pool.scrub is discarded as soon
    /// as it ends, taking any error with it. It is deprecated in 27.0 in favour of
    /// zpool.scrub.run, which 25.10 does not have.
    ///
    /// `action` is START, PAUSE or STOP; START also resumes.
    func scrubPool(name: String, action: String = "START") async throws -> Int {
        let params = try JSONSerialization.data(withJSONObject: [name, action])
        return try await call(method: "pool.scrub.scrub", params: params, as: Int.self)
    }

    // MARK: - Disks
    func fetchDisks() async throws -> [Disk] {
        struct Raw: Decodable {
            let name: String; let serial: String?; let model: String?
            let size: Int64?
            let identifier: String?; let description: String?; let type: String?; let bus: String?
            let rotationrate: Int?; let hddstandby: String?; let advpowermgmt: String?; let sed: Bool?
            // NOTE: disk.query in TrueNAS SCALE 25.x always returns pool=null;
            // pool membership is derived from pool topology in the ViewModel.
        }
        return try await call(method: "disk.query", as: [Raw].self).map { r in
            var disk = Disk(id: r.name, serial: r.serial ?? "—", model: r.model ?? "—",
                 size: r.size ?? 0, temperature: nil,
                 poolName: nil, smartStatus: .unknown,
                 readErrors: 0, writeErrors: 0, checksumErrors: 0, smartResults: [])
            if let identifier = r.identifier {
                disk.settings = DiskSettings(identifier: identifier, type: r.type, bus: r.bus, rotationRate: r.rotationrate,
                                             description: r.description ?? "", standby: r.hddstandby ?? "ALWAYS ON",
                                             powerManagement: r.advpowermgmt ?? "DISABLED", isSelfEncrypting: r.sed ?? false)
            }
            return disk
        }
    }

    func updateDisk(identifier: String, _ data: [String: String]) async throws {
        try await send("disk.update", [identifier, data])
    }

    // MARK: - Self-encrypting drives (27.0 and later, with a licence)

    /// `nil` when the server cannot tell. Asks the drive itself, so only for one at a time.
    func driveLock(name: String) async throws -> DriveLock? {
        struct Raw: Decodable { let sedStatus: String? }
        let params = try JSONSerialization.data(withJSONObject: [[["name", "=", name]], ["extra": ["sed_status": true]]] as [Any])
        return try await call(method: "disk.query", params: params, as: [Raw].self).first?.sedStatus.map(DriveLock.init)
    }

    /// Without a password the server uses the one it has for the drive, or the global one.
    func setUpDrive(name: String, password: String?) async throws { try await send("disk.setup_sed", [drive(name, password)]) }
    func unlockDrive(name: String, password: String?) async throws { try await send("disk.unlock_sed", [drive(name, password)]) }

    /// Erases the drive. The server does not check whether a pool uses it.
    func resetDrive(name: String, psid: String) async throws { try await send("disk.reset_sed", [["name": name, "psid": psid]]) }

    private func drive(_ name: String, _ password: String?) -> [String: String] {
        password.map { ["name": name, "password": $0] } ?? ["name": name]
    }

    /// Erases a disk. The server does not check whether an exported pool is on it.
    func wipeDisk(name: String, mode: WipeMode) async throws -> Int {
        try await start("disk.wipe", [name, mode.rawValue])
    }

    /// Returns a map of device name → temperature (°C) for all disks.
    /// Pass an empty array to get all disks; disk.temperatures expects [[name...]] params.
    func fetchDiskTemperatures() async throws -> [String: Double] {
        // Correct format: params = [[]] — outer array is the params array,
        // inner [] is the (empty) list of disk names meaning "all disks".
        let params = try JSONSerialization.data(withJSONObject: [[]] as [[String]])
        // A disk without a sensor (or spun down) reports null.
        return try await call(method: "disk.temperatures", params: params,
                              as: [String: Double?].self).compactMapValues { $0 }
    }

    /// Returns a map of device name → pool name using disk.details.
    /// This is the ONLY reliable way to get pool membership in SCALE 25.x,
    /// because disk.query always returns pool=null and the boot-pool disks
    /// don't appear in pool.query at all.
    func fetchDiskPoolMap() async throws -> [String: String] {
        struct DiskDetail: Decodable {
            let name: String
            let importedZpool: String?
            let exportedZpool: String?
        }
        struct Details: Decodable {
            let used: [DiskDetail]?
            let unused: [DiskDetail]?
        }
        let params = try JSONSerialization.data(withJSONObject:
            [["type": "BOTH", "join_partitions": false] as [String: Any]])
        let details = try await call(method: "disk.details", params: params, as: Details.self)
        var map = [String: String]()
        let all = (details.used ?? []) + (details.unused ?? [])
        for d in all {
            if let pool = d.importedZpool { map[d.name] = pool }
            else if let pool = d.exportedZpool { map[d.name] = pool + " (exported)" }
        }
        return map
    }

    /// Whether the server itself lists the disk as unused, with no trace of any pool.
    func isDiskUnused(_ name: String) async throws -> Bool {
        struct Detail: Decodable { let name: String; let importedZpool: String?; let exportedZpool: String? }
        struct Details: Decodable { let unused: [Detail] }
        let params = try JSONSerialization.data(withJSONObject: [["type": "UNUSED", "join_partitions": false] as [String: Any]])
        return try await call(method: "disk.details", params: params, as: Details.self).unused
            .contains { $0.name == name && $0.importedZpool == nil && $0.exportedZpool == nil }
    }
}
