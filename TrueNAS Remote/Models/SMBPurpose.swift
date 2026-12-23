import Foundation

/// What an SMB share is for, which decides the options it has.
nonisolated enum SMBPurpose: String, CaseIterable, Identifiable, Sendable {
    case standard = "DEFAULT_SHARE", timeMachine = "TIMEMACHINE_SHARE", multiprotocol = "MULTIPROTOCOL_SHARE"
    case timeLocked = "TIME_LOCKED_SHARE", privateDatasets = "PRIVATE_DATASETS_SHARE", external = "EXTERNAL_SHARE"
    case veeam = "VEEAM_REPOSITORY_SHARE", finalCut = "FCP_SHARE", legacy = "LEGACY_SHARE"
    var id: String { rawValue }

    /// Legacy only keeps old shares working, so it is offered only to shares that have it.
    static func choices(isAtLeast27: Bool, current: SMBPurpose?) -> [SMBPurpose] {
        allCases.filter { $0 == current || ($0 != .legacy && ($0 != .finalCut || isAtLeast27)) }
    }

    var title: String {
        switch self {
        case .standard:        "Default"
        case .timeMachine:     "Time Machine"
        case .multiprotocol:   "Shared with NFS Too"
        case .timeLocked:      "Time-Locked"
        case .privateDatasets: "Private Datasets"
        case .external:        "Redirect to Another Server"
        case .veeam:           "Veeam Repository"
        case .finalCut:        "Final Cut Pro"
        case .legacy:          "Legacy"
        }
    }
    var explanation: String {
        switch self {
        case .standard:        "Best for most shares."
        case .timeMachine:     "Backups of Macs. Needs Apple extensions in the SMB service settings."
        case .multiprotocol:   "For folders that NFS or apps change at the same time."
        case .timeLocked:      "Files can no longer be changed once the grace period has passed."
        case .privateDatasets: "Everyone who connects gets a dataset of their own."
        case .external:        "Sends clients on to shares of other servers."
        case .veeam:           "Tuned for Veeam backups with fast cloning."
        case .finalCut:        "Tuned for Final Cut Pro libraries."
        case .legacy:          "Made with an older version. It keeps all of its settings."
        }
    }

    struct Option: Identifiable, Sendable {
        enum Kind: Sendable { case toggle, number(unit: String), bytes, text, lines }
        let key: String
        let title: String
        let kind: Kind
        var id: String { key }
    }

    func options(isAtLeast27: Bool) -> [Option] {
        let mangling = Option(key: "aapl_name_mangling", title: "Apple-style file names", kind: .toggle)
        let schema = Option(key: "dataset_naming_schema", title: "Dataset names", kind: .text)
        let own: [Option] = switch self {
        case .standard, .multiprotocol: [mangling]
        case .timeMachine: [.init(key: "timemachine_quota", title: "Limit per Mac", kind: .bytes),
                            .init(key: "auto_snapshot", title: "Snapshot after each backup", kind: .toggle),
                            .init(key: "auto_dataset_creation", title: "One dataset per user", kind: .toggle), schema]
        case .timeLocked: [.init(key: "grace_period", title: "Grace period", kind: .number(unit: "seconds")), mangling]
        case .privateDatasets: [.init(key: "auto_quota", title: "Quota per user", kind: .number(unit: "GiB")), schema, mangling]
        case .external: [.init(key: "remote_path", title: "Targets", kind: .lines)]
        case .veeam, .finalCut: []
        case .legacy: [.init(key: "guestok", title: "Allow guests", kind: .toggle),
                       .init(key: "recyclebin", title: "Recycle bin", kind: .toggle),
                       .init(key: "shadowcopy", title: "Show snapshots as previous versions", kind: .toggle),
                       .init(key: "timemachine", title: "Time Machine", kind: .toggle),
                       .init(key: "timemachine_quota", title: "Time Machine limit", kind: .bytes),
                       .init(key: "home", title: "Home folders", kind: .toggle),
                       .init(key: "acl", title: "Access lists", kind: .toggle),
                       .init(key: "streams", title: "Alternate data streams", kind: .toggle),
                       .init(key: "durablehandle", title: "Durable handles", kind: .toggle),
                       .init(key: "fsrvp", title: "Remote snapshots (FSRVP)", kind: .toggle),
                       .init(key: "afp", title: "Compatible with old AFP shares", kind: .toggle), mangling,
                       .init(key: "path_suffix", title: "Path suffix", kind: .text)]
        }
        let hosts: [Option] = self != .external && (isAtLeast27 || self == .legacy)
            ? [.init(key: "hostsallow", title: "Allowed Hosts", kind: .lines), .init(key: "hostsdeny", title: "Denied Hosts", kind: .lines)] : []
        return own + hosts
    }
}

// MARK: - Who may use a share

nonisolated struct SMBAccess: Identifiable, Equatable, Sendable {
    enum Level: String, CaseIterable, Identifiable, Sendable {
        case read = "READ", change = "CHANGE", full = "FULL"
        var id: String { rawValue }
        var title: String { self == .full ? "Full Control" : rawValue.capitalized }
    }
    let id = UUID()
    let name: String
    let icon: String
    let who: JSONValue
    var level: Level?
    var isDenied: Bool

    static let everyone = SMBAccess(name: "Everyone", icon: "globe", who: .object(["ae_who_sid": .string("S-1-1-0")]), level: .read, isDenied: false)

    init(name: String, icon: String, who: JSONValue, level: Level?, isDenied: Bool) {
        self.name = name; self.icon = icon; self.who = who; self.level = level; self.isDenied = isDenied
    }

    init(_ json: Draft) {
        let sid = json.text("ae_who_sid")
        let isGroup = json["ae_who_id"].object?["id_type"]?.string != "USER"
        self.init(name: sid == "S-1-1-0" ? "Everyone" : json["ae_who_str"].string ?? sid,
                  icon: sid == "S-1-1-0" ? "globe" : isGroup ? "person.2" : "person",
                  who: .object(["ae_who_sid": .string(sid)]),
                  level: Level(rawValue: json.text("ae_perm")), isDenied: json.text("ae_type") == "DENIED")
    }

    init(_ account: SMBAccount) {
        self.init(name: account.name, icon: account.isGroup ? "person.2" : "person",
                  who: .object(["ae_who_id": .object(["id_type": .string(account.isGroup ? "GROUP" : "USER"), "id": .int(Int64(account.number))])]),
                  level: .change, isDenied: false)
    }

    /// `nil` for permissions the server reports but does not accept.
    var parameters: [String: Any]? {
        guard let level, case .object(var values) = who else { return nil }
        values["ae_perm"] = .string(level.rawValue)
        values["ae_type"] = .string(isDenied ? "DENIED" : "ALLOWED")
        return values.mapValues(\.any)
    }
}

nonisolated struct SMBAccount: Identifiable, Hashable, Sendable {
    let name: String
    let number: Int
    let isGroup: Bool
    var id: String { "\(isGroup)\(number)" }
}

nonisolated struct SMBSession: Identifiable, Sendable {
    let id: String
    let user: String
    let machine: String
    let dialect: String
    let isEncrypted: Bool
    let shares: [String]

    init(_ json: Draft) {
        id = json.text("session_id")
        user = json.text("username")
        machine = json["remote_machine"].string ?? json.text("hostname")
        dialect = json.text("session_dialect").replacingOccurrences(of: "SMB", with: "SMB ").replacingOccurrences(of: "_", with: ".")
        isEncrypted = !["", "-", "none"].contains(json["encryption"].object?["degree"]?.string ?? "")
        shares = (json["share_connections"].array ?? []).compactMap { $0.object?["service"]?.string }.filter { $0 != "IPC$" }
    }
}
