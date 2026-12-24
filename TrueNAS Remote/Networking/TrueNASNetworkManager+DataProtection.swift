import Foundation

extension TrueNASNetworkManager {

    // MARK: - BSON Date helper
    /// Decodes {"$date": ms} BSON wrapper used by TrueNAS task state timestamps.
    private struct TaskBSONDate: Decodable {
        let date: Date?
        private enum CodingKeys: String, CodingKey { case ms = "$date" }
        init(from decoder: Decoder) throws {
            if let c = try? decoder.container(keyedBy: CodingKeys.self),
               let ms = (try? c.decode(Double.self, forKey: .ms))
                     ?? (try? c.decode(Int64.self, forKey: .ms)).map(Double.init) {
                date = Date(timeIntervalSince1970: ms / 1000)
                return
            }
            if let svc = try? decoder.singleValueContainer(),
               let ts  = try? svc.decode(Double.self) {
                date = Date(timeIntervalSince1970: ts)
                return
            }
            date = nil
        }
    }

    // MARK: - Snapshot Tasks
    func fetchSnapshotTasks() async throws -> [SnapshotTask] {
        struct Raw: Decodable {
            let id: Int; let dataset: String; let recursive: Bool?
            let lifetimeValue: Int?; let lifetimeUnit: String?
            let enabled: Bool?
            let schedule: ScheduleRaw?
            struct ScheduleRaw: Decodable {
                let minute: String?; let hour: String?
                let dom: String?; let month: String?; let dow: String?
            }
        }
        let raws = try await call(method: "pool.snapshottask.query", as: [Raw].self)
        return raws.map { r in
            let lifetimeValue = r.lifetimeValue ?? 2
            let unit = (r.lifetimeUnit ?? "WEEK").lowercased()   // "DAY", or "WEEKS" on old servers
            let life = "\(lifetimeValue) \(unit.hasSuffix("s") ? String(unit.dropLast()) : unit)\(lifetimeValue == 1 ? "" : "s")"
            return SnapshotTask(
                id: r.id, dataset: r.dataset,
                recursive: r.recursive ?? false,
                lifetime: life,
                schedule: scheduleString(r.schedule?.hour, r.schedule?.minute,
                                         dow: r.schedule?.dow, dom: r.schedule?.dom),
                enabled: r.enabled ?? true,
                lastRunStatus: .unknown, lastRun: nil)
        }
    }

    func runSnapshotTask(id: Int) async throws {
        let params = try JSONSerialization.data(withJSONObject: [id])
        try await call(method: "pool.snapshottask.run", params: params)
    }

    // MARK: - Replication Tasks
    func fetchReplicationTasks() async throws -> [ReplicationTask] {
        struct Raw: Decodable {
            let id: Int; let name: String
            let sourceDatasets: [String]?; let targetDataset: String?
            let direction: String?; let transport: String?
            let schedule: ScheduleRaw?; let enabled: Bool?; let auto: Bool?
            let state: StateRaw?
            struct ScheduleRaw: Decodable {
                let hour: String?; let minute: String?
                let dow: String?; let dom: String?
            }
            struct StateRaw: Decodable { let state: String?; let datetime: TaskBSONDate?; let error: String? }
            let job: JobRaw?
            struct JobRaw: Decodable {
                struct Progress: Decodable { let percent: Double?; let description: String? }
                let progress: Progress?
            }
        }
        let raws = try await call(method: "replication.query", as: [Raw].self)
        return raws.map { r in
            ReplicationTask(
                id: r.id, name: r.name,
                sourcePath: r.sourceDatasets?.first ?? "—",
                targetPath: r.targetDataset ?? "—",
                direction: r.direction ?? "PUSH",
                transport: r.transport ?? "SSH",
                schedule: r.auto == false ? "Only when you start it" : r.schedule == nil ? "After each snapshot" : scheduleString(r.schedule?.hour, r.schedule?.minute,
                                         dow: r.schedule?.dow, dom: r.schedule?.dom),
                enabled: r.enabled ?? true,
                lastRunStatus: TaskRunStatus(server: r.state?.state),
                lastRun: r.state?.datetime?.date,
                progress: r.job?.progress?.percent.map { min(max($0 / 100, 0), 1) }, step: r.job?.progress?.description, problem: r.state?.error
            )
        }
    }

    func runReplicationTask(id: Int) async throws -> Int {
        let params = try JSONSerialization.data(withJSONObject: [id])
        return try await call(method: "replication.run", params: params, as: Int.self)
    }

    // MARK: - Cloud Sync Tasks
    func fetchCloudSyncTasks() async throws -> [CloudSyncTask] {
        struct Raw: Decodable {
            let id: Int; let description: String?; let direction: String?
            let path: String?; let credentials: CredsRaw?
            let schedule: ScheduleRaw?; let enabled: Bool?
            let job: JobRaw?
            struct CredsRaw: Decodable { let name: String? }
            struct ScheduleRaw: Decodable {
                let hour: String?; let minute: String?
                let dow: String?; let dom: String?
            }
            struct JobRaw: Decodable { let state: String?; let timeStarted: TaskBSONDate? }
        }
        return try await call(method: "cloudsync.query", as: [Raw].self).map { r in
            CloudSyncTask(
                id: r.id, description: r.description ?? "Cloud Sync \(r.id)",
                direction: r.direction ?? "PUSH", path: r.path ?? "—",
                provider: r.credentials?.name ?? "—",
                schedule: scheduleString(r.schedule?.hour, r.schedule?.minute,
                                         dow: r.schedule?.dow, dom: r.schedule?.dom),
                enabled: r.enabled ?? true,
                lastRunStatus: TaskRunStatus(server: r.job?.state),
                lastRun: r.job?.timeStarted?.date,
                bytesTransferred: nil
            )
        }
    }

    func runCloudSyncTask(id: Int, isTest: Bool = false) async throws -> Int {
        let params = try JSONSerialization.data(withJSONObject: isTest ? [id, ["dry_run": true]] as [Any] : [id] as [Any])
        return try await call(method: "cloudsync.sync", params: params, as: Int.self)
    }

    /// Stops a sync that is already running, including one started elsewhere.
    func abortCloudSyncTask(id: Int) async throws {
        let params = try JSONSerialization.data(withJSONObject: [id])
        try await call(method: "cloudsync.abort", params: params)
    }

    // MARK: - Rsync Tasks
    func fetchRsyncTasks() async throws -> [RsyncTask] {
        struct Raw: Decodable {
            let id: Int; let path: String?; let remotehost: String?
            let remoteport: Int?; let remotepath: String?; let direction: String?
            let schedule: ScheduleRaw?; let enabled: Bool?; let job: JobRaw?
            struct ScheduleRaw: Decodable {
                let hour: String?; let minute: String?
                let dow: String?; let dom: String?
            }
            struct JobRaw: Decodable { let state: String?; let timeStarted: TaskBSONDate? }
        }
        return try await call(method: "rsynctask.query", as: [Raw].self).map { r in
            RsyncTask(id: r.id, path: r.path ?? "—", remoteHost: r.remotehost ?? "—",
                      remotePort: r.remoteport ?? 22, remotePath: r.remotepath ?? "—",
                      direction: r.direction ?? "PUSH",
                      schedule: scheduleString(r.schedule?.hour, r.schedule?.minute,
                                               dow: r.schedule?.dow, dom: r.schedule?.dom),
                      enabled: r.enabled ?? true,
                      lastRunStatus: TaskRunStatus(server: r.job?.state),
                      lastRun: r.job?.timeStarted?.date)
        }
    }

    func runRsyncTask(id: Int) async throws -> Int {
        let params = try JSONSerialization.data(withJSONObject: [id])
        return try await call(method: "rsynctask.run", params: params, as: Int.self)
    }

    // MARK: - Scrub Tasks
    func fetchScrubTasks() async throws -> [ScrubTask] {
        struct Raw: Decodable {
            let id: Int
            let pool: AnyCodable?       // Int in 25.x, String in older versions
            let poolName: String?
            let enabled: Bool?
            let threshold: Int?; let schedule: CronSchedule?; let description: String?
        }
        return try await call(method: "pool.scrub.query", as: [Raw].self).map { r in
            let name: String = {
                if let s = r.poolName, !s.isEmpty { return s }
                switch r.pool?.value {
                case let i as Int:    return "Pool \(i)"
                case let s as String: return s
                default:              return "—"
                }
            }()
            return ScrubTask(id: r.id, poolID: r.pool?.value as? Int, poolName: name,
                      schedule: scheduleString(r.schedule?.hour, r.schedule?.minute,
                                               dow: r.schedule?.dow, dom: r.schedule?.dom),
                      cron: r.schedule ?? CronSchedule(), description: r.description ?? "",
                      enabled: r.enabled ?? true, threshold: r.threshold ?? 35,
                      lastRun: nil, lastRunDuration: nil,
                      lastRunStatus: .unknown, isRunning: false, progress: nil)
        }
    }

    /// `data` is what `pool.scrub.create` or `update` takes, as JSON.
    func saveScrub(id: Int?, _ data: Data) async throws {
        let object = try JSONSerialization.jsonObject(with: data)
        if let id { try await send("pool.scrub.update", [id, object]) } else { try await send("pool.scrub.create", [object]) }
    }

    func deleteScrub(id: Int) async throws { try await send("pool.scrub.delete", [id]) }

    func fetchResilver() async throws -> ResilverSettings {
        struct Raw: Decodable { let begin: String; let end: String; let enabled: Bool; let weekday: [Int] }
        let raw = try await call(method: "pool.resilver.config", as: Raw.self)
        return ResilverSettings(enabled: raw.enabled, begin: .init(raw.begin), end: .init(raw.end), days: Set(raw.weekday))
    }

    func updateResilver(_ settings: ResilverSettings) async throws {
        try await send("pool.resilver.update", [["enabled": settings.enabled, "begin": settings.begin.text,
                                                 "end": settings.end.text, "weekday": settings.days.sorted()] as [String: Any]])
    }

    // MARK: - Schedule helper
    /// Describes a cron schedule. Anything it cannot put into words is shown as
    /// the cron expression rather than guessed at.
    nonisolated func scheduleString(
        _ hour: String?, _ minute: String?,
        dow: String? = nil, dom: String? = nil
    ) -> String {
        guard let h = hour, let m = minute, !h.isEmpty, !m.isEmpty else { return "—" }
        let cron = "Cron: \(m) \(h) \(dom ?? "*") * \(dow ?? "*")"

        if h == "*" && m == "*" { return "Every minute" }
        guard let mInt = Int(m) else { return cron }
        if h == "*" { return "Every hour at :\(String(format: "%02d", mInt))" }
        guard let hInt = Int(h) else { return cron }

        let ampm = hInt >= 12 ? "PM" : "AM"
        let h12  = hInt % 12 == 0 ? 12 : hInt % 12
        let time = "\(h12):\(String(format: "%02d", mInt)) \(ampm)"

        // The server counts 1 = Monday … 7 = Sunday (0 is also Sunday).
        if let d = dow, d != "*", d != "?" {
            if d == "1-5" { return "Weekdays at \(time)" }
            if d == "1-7" || d == "0-6" { return "Daily at \(time)" }
            let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
            let parts = d.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let days = parts.compactMap { part -> String? in
                if let i = Int(part) { return names.indices.contains(i) ? names[i] : nil }
                return names.first { $0.lowercased() == part.lowercased() }
            }
            guard days.count == parts.count else { return cron }
            return "\(days.joined(separator: "/")) at \(time)"
        }

        if let dm = dom, dm != "*", dm != "?" {
            guard let day = Int(dm) else { return cron }
            let suffix = switch (day % 10, day % 100) {
            case (_, 11...13): "th"
            case (1, _): "st"
            case (2, _): "nd"
            case (3, _): "rd"
            default: "th"
            }
            return "Monthly on the \(day)\(suffix) at \(time)"
        }

        return "Daily at \(time)"
    }
}
