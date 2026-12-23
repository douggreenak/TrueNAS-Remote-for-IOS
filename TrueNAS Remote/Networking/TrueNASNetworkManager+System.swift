import Foundation

// Custom CodingKey for keys beginning with $ (e.g. TrueNAS BSON dates: {"$date": ms})
private struct BSONDateKey: CodingKey {
    var stringValue: String
    init?(stringValue: String) { self.stringValue = stringValue }
    var intValue: Int? { nil }
    init?(intValue: Int) { nil }
    static let date = BSONDateKey(stringValue: "$date")!
}

/// Decodes either a {"$date": ms} BSON wrapper or a plain Double epoch
nonisolated func decodeBSONDate(from decoder: Decoder) throws -> Date? {
    if let c = try? decoder.container(keyedBy: BSONDateKey.self),
       let ms = try? c.decode(Double.self, forKey: .date) {
        return Date(timeIntervalSince1970: ms / 1000)
    }
    if let svc = try? decoder.singleValueContainer(),
       let ts  = try? svc.decode(Double.self) {
        return Date(timeIntervalSince1970: ts)
    }
    return nil
}

extension TrueNASNetworkManager {

    // MARK: - System Info
    func fetchSystemInfo() async throws -> SystemInfo {
        struct Raw: Decodable {
            let version: String
            let hostname: String
            let uptimeSeconds: Double
            let physmem: Int64?
            let platform: String?
            let systemSerial: String?
            let loadavg: [Double]?
        }
        let raw = try await call(method: "system.info", as: Raw.self)
        return SystemInfo(
            version:       raw.version,
            hostname:      raw.hostname,
            uptimeSeconds: raw.uptimeSeconds,
            memoryTotal:   raw.physmem ?? 0,
            loadAvg1:      raw.loadavg?[safe: 0] ?? 0,
            loadAvg5:      raw.loadavg?[safe: 1] ?? 0,
            loadAvg15:     raw.loadavg?[safe: 2] ?? 0,
            platform:      raw.platform ?? "Generic",
            serialNumber:  raw.systemSerial ?? "—"
        )
    }

    // MARK: - Update
    /// The version that can be installed, or `nil` when the system is up to date.
    func fetchAvailableUpdate() async throws -> String? {
        struct Raw: Decodable {
            struct Status: Decodable { let newVersion: Version? }
            struct Version: Decodable { let version: String }
            struct Failure: Decodable { let reason: String }
            let code: String
            let status: Status?
            let error: Failure?
        }
        let raw = try await call(method: "update.status", as: Raw.self)
        if raw.code == "ERROR" { throw NetworkError.rpcError(-32001, raw.error?.reason ?? "The update check failed") }
        return raw.status?.newVersion?.version
    }

    // MARK: - Alerts
    func fetchAlerts() async throws -> [TrueNASAlert] {
        struct DateBox: Decodable {
            let dateMs: Double?
            init(from decoder: Decoder) throws {
                dateMs = (try? decodeBSONDate(from: decoder))
                    .map { $0.timeIntervalSince1970 * 1000 }
            }
        }
        struct Raw: Decodable {
            let uuid: String
            let level: String
            let formatted: String?
            let text: String?
            let source: String
            let datetime: DateBox
            let dismissed: Bool
        }
        let raws = try await call(method: "alert.list", as: [Raw].self)
        return raws.map { r in
            TrueNASAlert(
                id:        r.uuid,
                level:     AlertLevel(server: r.level),
                message:   r.formatted ?? r.text ?? "",
                source:    r.source,
                timestamp: r.datetime.dateMs.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date(),
                dismissed: r.dismissed
            )
        }
    }

    func dismissAlert(uuid: String) async throws {
        let params = try JSONSerialization.data(withJSONObject: [uuid])
        try await call(method: "alert.dismiss", params: params)
    }

    func restoreAlert(uuid: String) async throws {
        let params = try JSONSerialization.data(withJSONObject: [uuid])
        try await call(method: "alert.restore", params: params)
    }

    // MARK: - Boot Environments
    /// Method: boot.environment.query (NOT bootenv.query — renamed in TrueNAS 25.x)
    func fetchBootEnvironments() async throws -> [BootEnvironment] {
        struct DateBox: Decodable {
            let date: Date?
            init(from decoder: Decoder) throws { date = try? decodeBSONDate(from: decoder) }
        }
        struct Raw: Decodable {
            let id: String          // version string, e.g. "25.10.3.1" — also the display name
            let activated: Bool
            let active: Bool?       // currently booted
            let created: DateBox
            let usedBytes: Int64?   // snake_case → usedBytes via convertFromSnakeCase
            let keep: Bool?
            let canActivate: Bool?
        }
        let raws = try await call(method: "boot.environment.query", as: [Raw].self)
        return raws.map { r in
            BootEnvironment(
                id:          r.id,
                name:        r.id,           // id is the human-readable version string
                created:     r.created.date ?? Date(),
                size:        r.usedBytes ?? 0,
                isRunning:   r.active ?? false,
                isNext:      r.activated,
                canActivate: r.canActivate ?? true,
                keepForever: r.keep ?? false
            )
        }
    }

    func activateBootEnvironment(id: String) async throws {
        // The single argument is an object, not the bare name.
        let params = try JSONSerialization.data(withJSONObject: [["id": id]])
        try await call(method: "boot.environment.activate", params: params)
    }

    // MARK: - Users
    func fetchUsers() async throws -> [TrueNASUser] {
        try await call(method: "user.query", as: [Draft].self).map { TrueNASUser(settings: $0) }
    }

    // MARK: - Groups
    func fetchGroups() async throws -> [TrueNASGroup] {
        try await call(method: "group.query", as: [Draft].self).map { TrueNASGroup(settings: $0) }
    }

    // MARK: - Certificates
    func fetchCertificates() async throws -> [Certificate] {
        struct Raw: Decodable {
            let id: Int; let name: String
            let common: String?     // API field is "common" (not "common_name")
            let issuer: String?; let san: [String]?
            let from: String?; let until: String?
            let keyType: String?; let keyLength: Int?
        }
        return try await call(method: "certificate.query", as: [Raw].self).map { r in
            Certificate(id: r.id, name: r.name,
                        commonName: r.common ?? r.name,
                        issuer: r.issuer ?? "—",
                        san: r.san ?? [],
                        from: r.from.flatMap(Certificate.date),
                        until: r.until.flatMap(Certificate.date),
                        keyType: r.keyType ?? "RSA",
                        keyLength: r.keyLength ?? 2048)
        }
    }

    // MARK: - Audit Log
    func fetchAuditLog(limit: Int = 100) async throws -> [AuditEntry] {
        struct AuditDate: Decodable {
            let date: Date?
            init(from decoder: Decoder) throws { date = try? decodeBSONDate(from: decoder) }
        }
        struct Raw: Decodable {
            let auditId: String?
            let timestamp: AuditDate?
            let username: String?
            let service: String?
            let event: String?
            let success: Bool?
            let address: String?
        }
        // params: [{"query-options": {...}}]  — NOT [filters, options] (that format is rejected)
        let params = try JSONSerialization.data(withJSONObject: [
            ["query-options": ["limit": limit, "order_by": ["-message_timestamp"]]] as [String: Any]
        ])
        let raws = try await call(method: "audit.query", params: params, as: [Raw].self)
        return raws.map { r in
            AuditEntry(
                id:        r.auditId ?? UUID().uuidString,
                timestamp: r.timestamp?.date ?? Date(),
                username:  r.username ?? "—",
                service:   r.service  ?? "—",
                event:     r.event    ?? "—",
                success:   r.success  ?? true,
                address:   r.address  ?? "—",
                detail:    [:]
            )
        }
    }
}

// Safe array subscript
extension Array {
    nonisolated subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
