import Foundation

nonisolated struct TrueNASUser: Identifiable {
    let settings: Draft

    /// The server reports the primary group as an object but takes its number.
    init(settings: Draft) {
        var settings = settings
        if let id = settings["group"].object?["id"] { settings["group"] = id }
        self.settings = settings
    }

    /// The UID.
    var id: Int { Int(settings["uid"].int ?? -1) }
    /// The server's own number, which its methods take.
    var recordID: Int64 { settings["id"].int ?? -1 }
    var username: String { settings.text("username") }
    var fullName: String { settings.text("full_name") }
    var email: String { settings.text("email") }
    var shell: String { settings.text("shell") }
    var homeDir: String { settings.text("home") }
    var locked: Bool { settings.bool("locked") }
    var builtIn: Bool { settings.bool("builtin") }
    var roles: [String] { settings.strings("roles") }
    var sudoEnabled: Bool { !(settings.strings("sudo_commands") + settings.strings("sudo_commands_nopasswd")).isEmpty }
    var hasTwoFactor: Bool { settings.bool("twofactor_auth_configured") }
    /// Record numbers of every group, the primary one first.
    var groupIDs: [Int64] { [settings["group"].int].compactMap { $0 } + (settings["groups"].array ?? []).compactMap(\.int) }
}

nonisolated struct TrueNASGroup: Identifiable {
    let settings: Draft
    /// The GID.
    var id: Int { Int(settings["gid"].int ?? -1) }
    var recordID: Int64 { settings["id"].int ?? -1 }
    var name: String { settings["group"].string ?? settings.text("name") }
    /// Record numbers of the members.
    var users: [Int64] { (settings["users"].array ?? []).compactMap(\.int) }
    var builtIn: Bool { settings.bool("builtin") }
    /// What members may do on the server, if anything.
    var roles: [String] { settings.strings("roles") }
    var sudoEnabled: Bool { !(settings.strings("sudo_commands") + settings.strings("sudo_commands_nopasswd")).isEmpty }
}

/// Finds changes that would cut off the account this app is signed in with. The server
/// itself stops only some of them.
nonisolated struct LockoutGuard {
    /// Empty while unknown.
    let username: String
    let usesPassword: Bool
    /// Number of the API key in use, which is the part before the dash.
    let keyID: Int64?
    let users: [TrueNASUser]
    let groups: [TrueNASGroup]

    static func keyID(of apiKey: String) -> Int64? { apiKey.split(separator: "-").first.flatMap { Int64($0) } }

    private var me: TrueNASUser? { users.first { $0.username == username } }

    /// While the account is unknown, anyone with access to the server might be it.
    func isMe(_ user: Draft) -> Bool {
        username.isEmpty ? !user.strings("roles").isEmpty : user.text("username") == username
    }

    func userProblem(_ user: Draft, changes: Draft?) -> String? {
        guard isMe(user) else { return nil }
        let name = user.text("username")
        guard let changes else { return "You are signed in as \(name), so it cannot be deleted here." }
        if changes.bool("locked") { return "You are signed in as \(name). Locking it would lock you out." }
        if usesPassword {
            if changes.bool("password_disabled") { return "This app signs in as \(name) with a password, so passwords must stay on for it." }
            if changes.has("password") || changes.has("username") {
                return "This app signs in with this name and password. Change them in the web interface, then in App Settings."
            }
        }
        let old = Set(TrueNASUser(settings: user).groupIDs)
        var merged = user
        for key in ["group", "groups"] where changes.has(key) { merged[key] = changes[key] }
        let lost = old.subtracting(TrueNASUser(settings: merged).groupIDs)
        if let group = groups.first(where: { lost.contains($0.recordID) && !$0.roles.isEmpty }) {
            return "Your access to the server comes from the group \(group.name), so \(name) must stay in it."
        }
        return nil
    }

    func groupProblem(_ group: Draft, changes: Draft?) -> String? {
        guard let me, me.groupIDs.contains(group["id"].int ?? -1), !group.strings("roles").isEmpty else { return nil }
        if let changes {
            guard changes.has("users"), !(changes["users"].array ?? []).contains(.int(me.recordID)), me.settings["group"] != group["id"] else { return nil }
        }
        return "Your own access to the server comes from this group, so \(username) must stay in it."
    }

    /// `privilege` has its groups as GIDs.
    func privilegeProblem(_ privilege: Draft, changes: Draft?) -> String? {
        if changes == nil, privilege["builtin_name"].string != nil { return "Built-in privileges cannot be deleted." }
        let mine = Set((me?.groupIDs ?? []).compactMap { id in groups.first { $0.recordID == id }?.id }.map(Int64.init))
        let old = Set((privilege["local_groups"].array ?? []).compactMap(\.int))
        guard username.isEmpty ? !old.isEmpty : !old.isDisjoint(with: mine) else { return nil }
        let message = "Your own access to the server comes from this privilege, so it cannot be taken away here."
        guard let changes else { return message }
        if changes.has("local_groups") {
            let kept = Set((changes["local_groups"].array ?? []).compactMap(\.int))
            if username.isEmpty ? !old.isSubset(of: kept) : !old.intersection(mine).isSubset(of: kept) { return message }
        }
        if changes.has("roles"), !Set(privilege.strings("roles")).isSubset(of: changes.strings("roles")) { return message }
        return nil
    }

    func keyProblem(_ key: Draft, changes: Draft?) -> String? {
        guard !usesPassword, let keyID, key["id"].int == keyID else { return nil }
        if let changes, !changes.bool("reset"), !changes.has("expires_at") { return nil }
        return "This app signs in with this key. To replace it, make another key, enter it in App Settings, then come back."
    }
}
