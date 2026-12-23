import Foundation

/// Who may do what with a folder.
nonisolated struct FileACL: Sendable {
    enum Kind: String, Sendable {
        case nfs4 = "NFS4", posix = "POSIX1E", disabled = "DISABLED"
    }
    var kind: Kind
    var user: String
    var group: String
    /// Whether plain Unix permissions say everything there is to say.
    var isTrivial: Bool
    var mode: UnixMode
    var entries: [ACLEntry]
}

/// The nine read, write and execute bits.
nonisolated struct UnixMode: Equatable, Sendable {
    /// Includes the set-ID and sticky bits, which the app shows but does not change.
    var bits: Int

    init(_ mode: Int) { bits = mode & 0o7777 }

    /// `who`: 0 owner, 1 group, 2 everyone else. `what`: 0 read, 1 write, 2 execute.
    private func mask(_ who: Int, _ what: Int) -> Int { 1 << (8 - who * 3 - what) }

    subscript(who: Int, what: Int) -> Bool {
        get { bits & mask(who, what) != 0 }
        set { if newValue { bits |= mask(who, what) } else { bits &= ~mask(who, what) } }
    }

    var octal: String {
        let text = String(bits, radix: 8)
        return String(repeating: "0", count: max(0, 3 - text.count)) + text
    }

    func words(for who: Int) -> String {
        let words = ["Read", "Write", "Execute"].enumerated().filter { self[who, $0.offset] }.map(\.element)
        return words.isEmpty ? "None" : words.joined(separator: ", ")
    }
}

/// One line of an access list. Detailed NFSv4 permissions are kept as the server sent
/// them, so saving a list never widens or narrows an entry nobody touched.
nonisolated struct ACLEntry: Identifiable, Equatable, Sendable {
    enum Permissions: Equatable, Sendable {
        case basic(String)
        case detailed([String: Bool])
    }

    var id = UUID()
    /// As the server names it: owner@, group@, everyone@, USER, GROUP, USER_OBJ, GROUP_OBJ, OTHER or MASK.
    var tag: String
    var accountID: Int?
    var accountName: String?
    /// NFSv4 only.
    var isDeny = false
    var permissions: Permissions
    /// NFSv4 only.
    var flags: Permissions = .basic("INHERIT")
    /// POSIX only: applies to things created inside, not to the folder itself.
    var isDefault = false

    static let basicPermissions = ["FULL_CONTROL", "MODIFY", "READ", "TRAVERSE"]
    static let posixPermissions = ["READ", "WRITE", "EXECUTE"]

    var needsAccount: Bool { tag == "USER" || tag == "GROUP" }

    static func title(of tag: String) -> String {
        switch tag {
        case "owner@", "USER_OBJ":  "Owner"
        case "group@", "GROUP_OBJ": "Owning Group"
        case "everyone@":           "Everyone"
        case "OTHER":               "Everyone Else"
        case "MASK":                "Mask"
        case "USER":                "User"
        case "GROUP":               "Group"
        default:                    tag
        }
    }

    var title: String {
        guard needsAccount else { return Self.title(of: tag) }
        return accountName ?? accountID.map { "\(Self.title(of: tag)) \($0)" } ?? Self.title(of: tag)
    }

    static func title(ofPermission name: String) -> String {
        name.replacingOccurrences(of: "_", with: " ").capitalized.replacingOccurrences(of: "Acl", with: "ACL")
    }

    var summary: String {
        switch permissions {
        case .basic(let name): return Self.title(ofPermission: name)
        case .detailed(let all):
            let on = all.filter(\.value).keys
            if Set(all.keys).isSubset(of: Self.posixPermissions) {
                let words = Self.posixPermissions.filter(on.contains).map(Self.title(ofPermission:))
                return words.isEmpty ? "None" : words.joined(separator: ", ")
            }
            return "Custom (\(on.count) of \(all.count))"
        }
    }

    /// For NFSv4 entries: whether new things inside get this entry too.
    var isInherited: Bool {
        switch flags {
        case .basic(let name): name == "INHERIT"
        case .detailed(let all): all["FILE_INHERIT"] == true || all["DIRECTORY_INHERIT"] == true
        }
    }

    init(tag: String, permissions: Permissions, isDefault: Bool = false) {
        self.tag = tag
        self.permissions = permissions
        self.isDefault = isDefault
    }

    init?(_ json: [String: Any]) {
        func read(_ value: Any?) -> Permissions? {
            guard let object = value as? [String: Any] else { return nil }
            if let basic = object["BASIC"] as? String { return .basic(basic) }
            return .detailed(object.compactMapValues { $0 as? Bool })
        }
        guard let tag = json["tag"] as? String, let permissions = read(json["perms"]) else { return nil }
        self.tag = tag
        self.permissions = permissions
        flags = read(json["flags"]) ?? .basic("NOINHERIT")
        isDeny = json["type"] as? String == "DENY"
        isDefault = json["default"] as? Bool ?? false
        accountID = (json["id"] as? Int).flatMap { $0 < 0 ? nil : $0 }
        accountName = json["who"] as? String
    }

    func parameters(for kind: FileACL.Kind) -> [String: Any] {
        func write(_ value: Permissions) -> [String: Any] {
            switch value {
            case .basic(let name): ["BASIC": name]
            case .detailed(let all): all
            }
        }
        var data: [String: Any] = ["tag": tag, "perms": write(permissions)]
        // The number wins: a name may be missing, or belong to a directory that is offline.
        if needsAccount { if let accountID { data["id"] = accountID } else { data["who"] = accountName ?? "" } }
        if kind == .nfs4 {
            data["type"] = isDeny ? "DENY" : "ALLOW"
            data["flags"] = write(flags)
        } else {
            data["default"] = isDefault
        }
        return data
    }
}

nonisolated struct ACLPreset: Identifiable, Sendable {
    let id: Int
    let name: String
    let comment: String
    let entries: [ACLEntry]

    var title: String { name.replacingOccurrences(of: "_", with: " ").capitalized
        .replacingOccurrences(of: "Nfs4", with: "NFSv4").replacingOccurrences(of: "Posix", with: "POSIX").replacingOccurrences(of: "Smb", with: "SMB") }
}

/// How far below the folder a change reaches.
nonisolated struct PermissionScope: Equatable, Sendable {
    var recursive = false
    /// Only means something when `recursive`.
    var childDatasets = false

    var parameters: [String: Any] { ["recursive": recursive, "traverse": recursive && childDatasets] }

    var effect: String {
        if !recursive { return "Only this folder changes. What is already inside keeps its permissions." }
        return childDatasets
            ? "Permissions of everything inside are replaced, including in datasets below this one. This cannot be undone."
            : "Permissions of everything inside are replaced, except in datasets below this one. This cannot be undone."
    }
}
