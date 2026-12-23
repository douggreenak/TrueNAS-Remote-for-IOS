import Foundation

extension TrueNASNetworkManager {

    // MARK: - Datasets
    func fetchDatasets(pool: String? = nil) async throws -> [Dataset] {
        struct ZFSInt:   Decodable { let parsed: Int64? }
        // A plain number when counted by the query, a property object otherwise.
        struct ZFSCount: Decodable {
            let count: Int?
            private enum CodingKeys: String, CodingKey { case parsed }
            init(from decoder: Decoder) throws {
                if let n = try? decoder.singleValueContainer().decode(Int.self) {
                    count = n
                } else {
                    count = try? decoder.container(keyedBy: CodingKeys.self).decode(Int.self, forKey: .parsed)
                }
            }
        }
        struct UserProperties: Decodable { let comments: ZFSString? }
        struct ZFSString: Decodable { let value: String? }
        struct ZFSDouble: Decodable {
            let asDouble: Double?
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                if let s = try? c.decode(String.self, forKey: .parsed) {
                    asDouble = Double(s.replacingOccurrences(of: "x", with: ""))
                } else {
                    asDouble = try? c.decode(Double.self, forKey: .parsed)
                }
            }
            enum CodingKeys: String, CodingKey { case parsed }
        }
        struct Raw: Decodable {
            let id: String; let name: String; let pool: String
            let type: String?
            let encrypted: Bool?; let locked: Bool?
            let encryptionRoot: String?; let keyFormat: ZFSString?
            let children: [Raw]?
            let used:         ZFSInt?
            let available:    ZFSInt?
            let referenced:   ZFSInt?
            let compressratio: ZFSDouble?
            let dedupratio:   ZFSDouble?
            let snapshotCount: ZFSCount?
            let comments:     ZFSString?
            let userProperties: UserProperties?
            let compression: DatasetOption?
            let sync: DatasetOption?
            let deduplication: DatasetOption?
            let readonly: DatasetOption?
            let atime: DatasetOption?
            let exec: DatasetOption?
            let snapdir: DatasetOption?
            let checksum: DatasetOption?
            let recordsize: DatasetOption?
            let quota: DatasetOption?
            let refquota: DatasetOption?
            let reservation: DatasetOption?
            let refreservation: DatasetOption?
            let volsize: DatasetOption?
            let tier: DatasetTier?
        }

        // params: [filters, options]. `flat` defaults to true, which would list every
        // child a second time at the top level. Filtering on the pool's root dataset
        // returns it with its children nested.
        let filters: [Any] = pool.map { [["id", "=", $0]] } ?? []
        let params = try JSONSerialization.data(withJSONObject: [
            filters,
            ["extra": ["flat": false, "snapshots_count": true]]
        ] as [Any])

        let raws = try await call(method: "pool.dataset.query", params: params, as: [Raw].self)

        func convert(_ r: Raw) -> Dataset {
            let enc: EncryptionStatus = {
                guard r.encrypted == true else { return .unencrypted }
                return .encrypted(locked: r.locked ?? false)
            }()
            return Dataset(
                id:                 r.id,
                name:               r.name.components(separatedBy: "/").last ?? r.name,
                pool:               r.pool,
                type:               DatasetType(rawValue: r.type ?? "FILESYSTEM") ?? .filesystem,
                usedBytes:          r.used?.parsed        ?? 0,
                availableBytes:     r.available?.parsed   ?? 0,
                referencedBytes:    r.referenced?.parsed  ?? 0,
                compressionRatio:   r.compressratio?.asDouble ?? 1.0,
                deduplicationRatio: r.dedupratio?.asDouble  ?? 1.0,
                encryption:         enc,
                encryptionRoot:     r.encryptionRoot,
                usesPassphrase:     r.keyFormat?.value?.uppercased() == "PASSPHRASE",
                snapshotCount:      r.snapshotCount?.count ?? 0,
                children:           (r.children ?? []).map { convert($0) },
                comments:           r.userProperties?.comments?.value ?? r.comments?.value ?? "",
                options:            ["compression": r.compression, "sync": r.sync, "deduplication": r.deduplication,
                                     "readonly": r.readonly, "atime": r.atime, "exec": r.exec,
                                     "snapdir": r.snapdir, "checksum": r.checksum, "recordsize": r.recordsize,
                                     "quota": r.quota, "refquota": r.refquota, "reservation": r.reservation,
                                     "refreservation": r.refreservation, "volsize": r.volsize].compactMapValues { $0 },
                tier:               r.tier
            )
        }
        return raws.map { convert($0) }
    }

    // MARK: - Tier (27.0 and later, with a licence)
    func setTier(dataset: String, _ kind: DatasetTier.Kind, moveExisting: Bool) async throws {
        try await send("zfs.tier.dataset_set_tier", [
            ["dataset_name": dataset, "tier_type": kind.rawValue, "move_existing_data": moveExisting] as [String: Any]
        ])
    }

    func cancelTierMove(_ id: String) async throws {
        try await send("zfs.tier.rewrite_job_cancel", [["tier_job_id": id]])
    }

    // MARK: - Snapshots
    func fetchSnapshots(dataset: String) async throws -> [Snapshot] {
        struct BytesProp:    Decodable { let parsed: Int64? }
        struct CreationProp: Decodable { let rawvalue: String? }
        struct Props: Decodable {
            let creation:   CreationProp?
            let referenced: BytesProp?
            let used:       BytesProp?
        }
        struct Raw: Decodable {
            let id:           String
            let dataset:      String
            let snapshotName: String
            let properties:   Props?
            let holds:        [String: Int]?       // e.g. {"truenas": 1700000000}
        }

        // params: [filters, options]
        let params = try JSONSerialization.data(withJSONObject: [
            [["dataset", "=", dataset]],
            // Properties and holds are only returned when asked for.
            // No limit: rolling back must know of every newer snapshot.
            ["extra": ["properties": ["creation", "used", "referenced"], "holds": true]] as [String: Any]
        ] as [Any])
        let raws = try await call(method: "pool.snapshot.query", params: params, as: [Raw].self)

        return raws.map { r in
            let created: Date = {
                guard let raw  = r.properties?.creation?.rawvalue,
                      let secs = TimeInterval(raw) else { return Date() }
                return Date(timeIntervalSince1970: secs)
            }()
            return Snapshot(
                id:              r.id,
                dataset:         r.dataset,
                name:            r.snapshotName,
                created:         created,
                referencedBytes: r.properties?.referenced?.parsed ?? 0,
                usedBytes:       r.properties?.used?.parsed       ?? 0,
                holdCount:       r.holds?.count ?? 0
            )
        }
        .sorted { $0.created > $1.created }
    }

    func createSnapshot(dataset: String, name: String, recursive: Bool = false) async throws {
        let params = try JSONSerialization.data(withJSONObject: [
            ["dataset": dataset, "name": name, "recursive": recursive] as [String: Any]
        ])
        try await call(method: "pool.snapshot.create", params: params)
    }

    func deleteSnapshot(id: String) async throws {
        let params = try JSONSerialization.data(withJSONObject: [id])
        try await call(method: "pool.snapshot.delete", params: params)
    }

    /// `destroyingNewer` is needed when later snapshots exist; it destroys them.
    func rollbackSnapshot(id: String, destroyingNewer: Bool) async throws {
        try await send("pool.snapshot.rollback", [id, ["recursive": destroyingNewer]])
    }

    func cloneSnapshot(id: String, to dataset: String) async throws {
        try await send("pool.snapshot.clone", [["snapshot": id, "dataset_dst": dataset]])
    }

    /// `newID` is the full name, including the dataset. The server insists on `force`,
    /// because it does not check what uses the snapshot.
    func renameSnapshot(id: String, newID: String) async throws {
        try await send("pool.snapshot.rename", [id, ["new_name": newID, "force": true]])
    }

    func setHold(_ held: Bool, onSnapshot id: String) async throws {
        try await send(held ? "pool.snapshot.hold" : "pool.snapshot.release", [id])
    }

    // MARK: - Changing datasets
    // These take the whole parameter list as JSON, since a dictionary of `Any` cannot cross actors.
    func createDataset(params: Data) async throws {
        try await call(method: "pool.dataset.create", params: params)
    }

    func updateDataset(params: Data) async throws {
        try await call(method: "pool.dataset.update", params: params)
    }

    /// Also deletes the shares and tasks that use it.
    func deleteDataset(id: String, recursive: Bool) async throws {
        try await send("pool.dataset.delete", [id, ["recursive": recursive]])
    }

    /// Shares, tasks and services that use a dataset, one line each.
    func datasetAttachments(id: String) async throws -> [String] {
        struct Raw: Decodable { let type: String; let attachments: [String] }
        let params = try JSONSerialization.data(withJSONObject: [id])
        return try await call(method: "pool.dataset.attachments", params: params, as: [Raw].self)
            .map { "\($0.type): \($0.attachments.joined(separator: ", "))" }
    }

    // MARK: - Quotas
    func fetchQuotas(dataset: String, kind: AccountQuota.Kind) async throws -> [AccountQuota] {
        struct Raw: Decodable {
            let id: Int; let name: String?
            let usedBytes: Int64?; let quota: Int64?; let objUsed: Int64?; let objQuota: Int64?
        }
        let params = try JSONSerialization.data(withJSONObject: [dataset, kind.rawValue])
        return try await call(method: "pool.dataset.get_quota", params: params, as: [Raw].self).map {
            AccountQuota(xid: $0.id, name: $0.name, usedBytes: $0.usedBytes ?? 0, quota: $0.quota ?? 0,
                         objectsUsed: $0.objUsed ?? 0, objectQuota: $0.objQuota ?? 0)
        }
    }

    /// Zero removes a limit.
    func setQuota(dataset: String, kind: AccountQuota.Kind, account: String, bytes: Int64, objects: Int64) async throws {
        try await send("pool.dataset.set_quota", [dataset, [
            ["quota_type": kind.rawValue, "id": account, "quota_value": bytes],
            ["quota_type": kind.rawValue + "OBJ", "id": account, "quota_value": objects],
        ]])
    }

    // MARK: - Encryption
    // The first four are jobs and return their ID.

    /// Only the encryption root of datasets with a passphrase can be locked.
    func lockDataset(id: String, force: Bool) async throws -> Int {
        try await start("pool.dataset.lock", [id, ["force_umount": force]])
    }

    /// Without a secret the server uses the key it has stored.
    func unlockDataset(id: String, secret: DatasetSecret?, recursive: Bool, force: Bool) async throws -> Int {
        var datasets: [[String: Any]] = []
        if let secret { datasets = [["name": id, "recursive": recursive].merging(secret.parameters) { $1 }] }
        return try await start("pool.dataset.unlock", [id, ["recursive": recursive, "force": force, "datasets": datasets] as [String: Any]])
    }

    func changeKey(dataset: String, to secret: DatasetSecret) async throws -> Int {
        try await start("pool.dataset.change_key", [dataset, secret.parameters])
    }

    func exportKey(dataset: String) async throws -> Int {
        try await start("pool.dataset.export_key", [dataset])
    }

    func inheritEncryption(dataset: String) async throws {
        try await send("pool.dataset.inherit_parent_encryption_properties", [dataset])
    }

    /// Starts a job.
    func start(_ method: String, _ params: [Any]) async throws -> Int {
        try await call(method: method, params: try JSONSerialization.data(withJSONObject: params), as: Int.self)
    }

    /// Calls a method whose result does not matter.
    func send(_ method: String, _ params: [Any]) async throws {
        try await call(method: method, params: try JSONSerialization.data(withJSONObject: params))
    }
}

// MARK: - Generic Codable value wrapper (used by DataProtection scrub task pool field)
nonisolated struct AnyCodable: Codable {
    let value: Any?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self)    { value = i; return }
        if let d = try? c.decode(Double.self) { value = d; return }
        if let s = try? c.decode(String.self) { value = s; return }
        if let b = try? c.decode(Bool.self)   { value = b; return }
        value = nil
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch value {
        case let i as Int:    try c.encode(i)
        case let d as Double: try c.encode(d)
        case let s as String: try c.encode(s)
        case let b as Bool:   try c.encode(b)
        default:              try c.encodeNil()
        }
    }
}
