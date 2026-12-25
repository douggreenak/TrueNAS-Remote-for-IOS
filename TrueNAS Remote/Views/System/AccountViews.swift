import SwiftUI

// MARK: - The kinds of objects

extension ObjectType {
    static func user(_ lockout: LockoutGuard) -> ObjectType {
        ObjectType(
            service: "user", name: "User", plural: "Users", icon: "person",
            shownFields: ["username", "full_name", "email", "uid", "password", "password_disabled", "group", "home", "shell", "sshpubkey", "smb", "locked"],
            blank: Draft(["username": .string(""), "full_name": .string(""), "group_create": .bool(true), "groups": .array([]), "smb": .bool(true),
                          "password_disabled": .bool(false), "ssh_password_enabled": .bool(false), "home": .string("/var/empty"),
                          "shell": .string("/usr/sbin/nologin"), "sudo_commands": .array([]), "sudo_commands_nopasswd": .array([])]),
            title: { $0.text("username") },
            isValid: { user in
                !user.text("username").isEmpty && !user.text("full_name").isEmpty
                    && (user.has("id") || user.bool("password_disabled") || !user.text("password").isEmpty)
            },
            prepare: { draft in
                var draft = draft
                if draft.text("password").isEmpty { draft.values["password"] = nil }
                if draft.bool("group_create") { draft.values["group"] = nil }
                return draft
            },
            refusal: lockout.userProblem)
    }

    static func group(_ lockout: LockoutGuard) -> ObjectType {
        ObjectType(
            service: "group", name: "Group", plural: "Groups", icon: "person.3", shownFields: ["name", "gid"],
            blank: Draft(["name": .string(""), "smb": .bool(true), "users": .array([]), "sudo_commands": .array([]), "sudo_commands_nopasswd": .array([])]),
            title: { $0.text("name") }, isValid: { !$0.text("name").isEmpty },
            deletionEffects: { _ in ["Members lose whatever access the group gives them.", "The members themselves stay."] },
            refusal: lockout.groupProblem)
    }

    static func privilege(_ lockout: LockoutGuard) -> ObjectType {
        ObjectType(
            service: "privilege", name: "Privilege", plural: "Privileges", icon: "person.badge.key",
            explanation: "What members of a group may do on the server.", shownFields: ["name", "web_shell"],
            blank: Draft(["name": .string(""), "local_groups": .array([]), "ds_groups": .array([]), "roles": .array([]), "web_shell": .bool(false)]),
            title: { $0.text("name") },
            detail: { $0.strings("roles").map(roleTitle).joined(separator: ", ") },
            isValid: { !$0.text("name").isEmpty },
            normalize: { privilege in
                // Groups are reported whole but taken as GIDs, or SIDs for a directory service.
                var privilege = privilege
                privilege["local_groups"] = .array((privilege["local_groups"].array ?? []).compactMap { $0.object?["gid"] })
                privilege["ds_groups"] = .array((privilege["ds_groups"].array ?? []).compactMap { group in
                    group.object?["sid"].flatMap { $0 == .null ? nil : $0 } ?? group.object?["gid"]
                })
                return privilege
            },
            deletionEffects: { _ in ["Members of its groups lose what it allows."] },
            refusal: lockout.privilegeProblem)
    }

    static func apiKey(_ lockout: LockoutGuard) -> ObjectType {
        ObjectType(
            service: "api_key", name: "API Key", plural: "API Keys", icon: "key",
            explanation: "Apps and scripts sign in with these. A key can do what its account can, and is shown only when it is made.",
            shownFields: ["name", "username", "expires_at"],
            blank: Draft(["name": .string(""), "username": .string(""), "expires_at": .null]),
            title: { $0.text("name") },
            detail: { key in
                [key.text("username"), key["id"].int == lockout.keyID && !lockout.usesPassword ? "used by this app" : "", key.bool("revoked") ? "revoked" : ""]
                    .filter { !$0.isEmpty }.joined(separator: ", ")
            },
            isValid: { !$0.text("name").isEmpty && !$0.text("username").isEmpty },
            deletionEffects: { _ in ["Whatever uses it can no longer sign in."] },
            secrets: { $0["key"].string.map { IssuedSecrets(title: "API Key", items: [("Key", $0)]) } },
            refusal: lockout.keyProblem)
    }

    /// "SHARING_SMB_WRITE" becomes "Sharing SMB write".
    nonisolated static func roleTitle(_ role: String) -> String {
        let short: Set<String> = ["SMB", "NFS", "FTP", "S3", "VM", "API", "NVME", "ISCSI", "KMIP", "UPS", "SNMP"]
        let words = role.split(separator: "_").map { short.contains(String($0)) ? String($0) : $0.lowercased() }.joined(separator: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

// MARK: - Fields

/// Switches for the groups worth offering: those made by people, those that give access
/// to the server, and those already chosen.
private struct GroupToggles: View {
    let groups: [TrueNASGroup]
    /// The number that `chosen` holds: the record number or the GID.
    let number: (TrueNASGroup) -> Int64
    @Binding var chosen: [JSONValue]

    var body: some View {
        let offered = groups.filter { !$0.builtIn || !$0.roles.isEmpty || chosen.contains(.int(number($0))) }
        if offered.isEmpty { Text("No groups").foregroundStyle(.secondary) }
        ForEach(offered) { group in
            Toggle(isOn: Binding(get: { chosen.contains(.int(number(group))) }, set: { on in
                chosen.removeAll { $0 == .int(number(group)) }
                if on { chosen.append(.int(number(group))) }
            })) {
                Text(group.name)
                if !group.roles.isEmpty { Text(group.roles.map(ObjectType.roleTitle).joined(separator: ", ")).lineLimit(2) }
            }
        }
    }
}

private struct SudoSections: View {
    @Binding var draft: Draft
    var body: some View {
        StringListSection(title: "Sudo Commands", prompt: "/usr/bin/\u{2026} or ALL", footer: "Commands that may be run as root after giving a password.",
                          items: $draft.strings("sudo_commands"))
        StringListSection(title: "Sudo Without Password", prompt: "/usr/bin/\u{2026} or ALL", items: $draft.strings("sudo_commands_nopasswd"))
    }
}

struct UserFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    let groups: [TrueNASGroup]
    let isMe: Bool
    @State private var first: Draft
    @State private var shells: [String: String] = [:]

    init(draft: Binding<Draft>, errors: FormErrors, groups: [TrueNASGroup], isMe: Bool) {
        _draft = draft
        self.errors = errors
        self.groups = groups
        self.isMe = isMe
        _first = State(initialValue: draft.wrappedValue)
    }

    private var exists: Bool { first.has("id") }
    /// The server's own accounts keep their name, groups and home.
    private var isFixed: Bool { first.bool("immutable") }

    var body: some View {
        Section {
            TextSetting(title: "Full name", key: "full_name", draft: $draft, errors: errors, prompt: "Required")
            TextSetting(title: "Username", key: "username", draft: $draft, errors: errors, prompt: "Required").disabled(isFixed)
            TextSetting(title: "Email", key: "email", draft: $draft, errors: errors, emptyAsNull: true)
            if !exists { NumberSetting(title: "User ID", key: "uid", draft: $draft, errors: errors) }
        }
        .task(id: draft["groups"]) {
            // Some shells are only for members of certain groups.
            let ids = (draft["groups"].array ?? []).map(\.any)
            guard let params = try? JSONSerialization.data(withJSONObject: [ids]) else { return }
            if let choices = await optional("the shells", { try await TrueNASNetworkManager.shared.call(method: "user.shell_choices", params: params, as: Draft.self) }) {
                shells = choices.values.compactMapValues(\.string)
            }
        }
        Section {
            if !draft.bool("password_disabled") {
                ValidatedField(key: "password", errors: errors) {
                    SecureField(exists ? "New password" : "Password", text: $draft.text("password")).textContentType(.newPassword)
                        .accessibilityIdentifier("newPassword")
                }
            }
            ValidatedField(key: "password_disabled", errors: errors) { Toggle("No password sign-in", isOn: $draft.bool("password_disabled")) }
            if exists { ValidatedField(key: "locked", errors: errors) { Toggle("Locked", isOn: $draft.bool("locked")).disabled(isMe) } }
            ValidatedField(key: "smb", errors: errors) { Toggle("Can use SMB shares", isOn: $draft.bool("smb")).disabled(isFixed) }
            if draft.has("webshare") { Toggle("Can use WebShares", isOn: $draft.bool("webshare")) }
        } header: { Text("Sign-in") } footer: {
            Text(isMe ? "You are signed in as this user, so it cannot be locked here."
                 : exists ? "Leave the password empty to keep it. Turning on SMB needs the password again." : "")
        }
        Section {
            if !exists { Toggle("Make a group of the same name", isOn: $draft.bool("group_create")) }
            if exists || !draft.bool("group_create") {
                ValidatedField(key: "group", errors: errors) {
                    ReferencePicker(title: "Primary group", key: "group", draft: $draft, options: groups.map { ($0.recordID, $0.name) }).disabled(isFixed)
                }
            }
            GroupToggles(groups: groups, number: \.recordID, chosen: Binding(get: { draft["groups"].array ?? [] }, set: { draft["groups"] = .array($0) }))
        } header: { Text("Groups") } footer: { Text("Groups that show what they allow give access to the server itself.") }
        Section {
            ValidatedField(key: "home", errors: errors) { FolderField(title: "/mnt/pool/home", path: $draft.text("home")) }
            if draft.text("home") != first.text("home") { Toggle("Make a folder for this user inside", isOn: $draft.bool("home_create")) }
        } header: { Text("Home Folder") } footer: { Text("/var/empty means none.") }
        .disabled(isFixed)
        Section {
            ValidatedField(key: "shell", errors: errors) {
                let current = draft.text("shell")
                Picker("Shell", selection: $draft.text("shell")) {
                    ForEach(shells.keys.sorted() + (shells[current] == nil ? [current] : []), id: \.self) { Text(shells[$0] ?? $0).tag($0) }
                }
            }
            Toggle("SSH with a password", isOn: $draft.bool("ssh_password_enabled"))
            ValidatedField(key: "sshpubkey", errors: errors) {
                TextField("Public SSH keys, one per line", text: $draft.text("sshpubkey", emptyAsNull: true), axis: .vertical)
                    .font(.caption.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never).lineLimit(1...8)
            }
        } header: { Text("Terminal") } footer: { Text("SSH keys need a home folder on a pool.") }
        SudoSections(draft: $draft)
    }
}

struct GroupFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    let users: [TrueNASUser]

    var body: some View {
        let members = draft["users"].array ?? []
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required").disabled(draft.bool("immutable"))
            if !draft.has("id") { NumberSetting(title: "Group ID", key: "gid", draft: $draft, errors: errors) }
            Toggle("Can be used by SMB", isOn: $draft.bool("smb")).disabled(draft.bool("immutable"))
        }
        Section("Members") {
            ForEach(users.filter { !$0.builtIn || !$0.roles.isEmpty || members.contains(.int($0.recordID)) }) { user in
                Toggle(user.username, isOn: Binding(get: { members.contains(.int(user.recordID)) }, set: { on in
                    draft["users"] = .array(members.filter { $0 != .int(user.recordID) } + (on ? [.int(user.recordID)] : []))
                }))
            }
        }
        SudoSections(draft: $draft)
    }
}

struct PrivilegeFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    let groups: [TrueNASGroup]
    @State private var roles: [String] = []

    var body: some View {
        let isBuiltIn = draft["builtin_name"].string != nil
        let current = draft.strings("roles")
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required").disabled(isBuiltIn)
            ValidatedField(key: "web_shell", errors: errors) { Toggle("Can open the server\u{2019}s terminal", isOn: $draft.bool("web_shell")) }
        }
        .task {
            let all = (await optional("the roles") { try await TrueNASNetworkManager.shared.call(method: "privilege.roles", as: [Draft].self) }) ?? []
            // Others are the server's own building blocks, which it no longer takes here.
            roles = all.filter { !$0.bool("builtin") }.map { $0.text("name") }.sorted()
        }
        Section {
            ChoiceToggles(choices: (roles + current.filter { !roles.contains($0) }).map { ($0, ObjectType.roleTitle($0)) }, chosen: $draft.strings("roles"))
        } header: { Text("Allows") } footer: { if isBuiltIn { Text("What built-in privileges allow cannot be changed.") } }
        .disabled(isBuiltIn)
        Section("Groups") {
            GroupToggles(groups: groups, number: { Int64($0.id) },
                         chosen: Binding(get: { draft["local_groups"].array ?? [] }, set: { draft["local_groups"] = .array($0) }))
        }
    }
}

struct APIKeyFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var exists: Bool

    init(draft: Binding<Draft>, errors: FormErrors) {
        _draft = draft
        self.errors = errors
        _exists = State(initialValue: draft.wrappedValue.has("id"))
    }

    var body: some View {
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            ValidatedField(key: "username", errors: errors) {
                if exists { LabeledContent("Account", value: draft["username"].string ?? "Gone") }
                // Only accounts with access to the server can have keys.
                else { AccountPicker(title: "Account", key: "username", draft: $draft) { !$0.roles.isEmpty } }
            }
            ValidatedField(key: "expires_at", errors: errors) { ExpirySetting(key: "expires_at", draft: $draft) }
        }
        if draft.bool("revoked") {
            Section { Text(draft["revoked_reason"].string ?? "The server revoked this key.").foregroundStyle(.orange) }
        }
        if exists {
            Section { Toggle("Make a new key", isOn: $draft.bool("reset")) }
            footer: { Text("The old key stops working at once.") }
        }
    }
}

// MARK: - User page

struct UserDetailView: View {
    let id: Int
    let lockout: LockoutGuard
    @Environment(SystemViewModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var pending: PendingAction?
    @State private var issued: IssuedSecrets?

    private var user: TrueNASUser? { vm.users.first { $0.id == id } }

    var body: some View {
        List {
            if let user {
                let isMe = !lockout.username.isEmpty && user.username == lockout.username
                Section {
                    LabeledContent("Full name", value: user.fullName)
                    if !user.email.isEmpty { LabeledContent("Email", value: user.email) }
                    LabeledContent("User ID") { Text(verbatim: "\(user.id)") }
                    LabeledContent("Status", value: user.locked ? "Locked" : isMe ? "You are signed in as this user" : "Active")
                    LabeledContent("Two-factor sign-in", value: user.hasTwoFactor ? "Set up" : "Not set up")
                }
                Section("Access") {
                    LabeledContent("SMB shares", value: user.settings.bool("smb") ? "Yes" : "No")
                    LabeledContent("Shell", value: user.shell)
                    LabeledContent("Home", value: user.homeDir)
                    LabeledContent("SSH key", value: user.settings.text("sshpubkey").isEmpty ? "None" : "Yes")
                    LabeledContent("Server access", value: user.roles.isEmpty ? "None" : user.roles.map(ObjectType.roleTitle).joined(separator: ", "))
                }
                Section("Groups") {
                    ForEach(user.groupIDs, id: \.self) { id in Text(vm.groups.first { $0.recordID == id }?.name ?? "Group \(id)") }
                }
                if user.settings["local"].bool ?? true {
                    Section {
                        Button("Edit", systemImage: "pencil") { isEditing = true }.requires("user.update")
                        Button(user.hasTwoFactor ? "Replace Two-Factor Code" : "Set Up Two-Factor", systemImage: "lock.rotation") { confirmTwoFactor(user, isMe: isMe) }
                            .requires("user.renew_2fa_secret")
                        if user.hasTwoFactor {
                            DestructiveRow("Remove Two-Factor", systemImage: "lock.open") {
                                pending = PendingAction(title: "Remove Two-Factor", target: user.username, effects: ["Signing in no longer asks this user for a code."],
                                                        button: "Remove") { run("Two-factor removed") { try await $0.send("user.unset_2fa_secret", [user.username]) } }
                            }
                            .requires("user.unset_2fa_secret")
                        }
                        if !user.builtIn {
                            DestructiveRow("Delete", systemImage: "trash") { confirmDeletion(of: user) }.requires("user.delete")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .tightTop()
        .navigationTitle(user?.username ?? "User")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .accessNotice("user.update")
        .confirmation($pending)
        .sheet(isPresented: $isEditing) {
            if let user {
                ObjectForm(type: .user(lockout), object: user.settings, saved: { await vm.refresh(force: true) }) {
                    UserFields(draft: $0, errors: $1, groups: vm.groups, isMe: lockout.isMe(user.settings))
                }
            }
        }
        .background { Color.clear.sheet(item: $issued) { IssuedSecretsView(secrets: $0) } }
        .errorAlert(Bindable(vm).errorMessage)
        .onChange(of: user == nil) { _, isGone in if isGone { dismiss() } }
    }

    private func run(_ done: String, _ action: @escaping (TrueNASNetworkManager) async throws -> Void) {
        Task {
            do {
                try await action(.shared)
                Notices.shared.show(done)
            } catch { vm.errorMessage = error.localizedDescription }
            await vm.refresh(force: true)
        }
    }

    private func confirmTwoFactor(_ user: TrueNASUser, isMe: Bool) {
        var effects = ["You get a code to scan with an authenticator app."]
        if user.hasTwoFactor { effects.append("The codes used until now stop working.") }
        if isMe { effects.append("This is the account you are signed in with. Scan the code before you close it, or you may not get back in.") }
        pending = PendingAction(title: "Two-Factor Sign-in", target: user.username, effects: effects, button: "Continue") {
            run("Two-factor set up") { network in issued = try await network.renewTwoFactor(for: user.username) }
        }
    }

    private func confirmDeletion(of user: TrueNASUser) {
        if let problem = lockout.userProblem(user.settings, changes: nil) { vm.errorMessage = problem; return }
        pending = PendingAction(title: "Delete User", target: user.username, requiresName: true,
                                effects: ["\(user.username) can no longer sign in or use shares.", "Their API keys stop working.", "Their files stay."],
                                button: "Delete User") {
            Task {
                do {
                    try await TrueNASNetworkManager.shared.remove("user.delete", id: Int(user.recordID))
                    Notices.shared.show("\(user.username) deleted")
                } catch { vm.errorMessage = error.localizedDescription }
                await vm.refresh(force: true)
            }
        }
    }
}

extension TrueNASNetworkManager {
    /// Makes a new two-factor secret. It replaces the old one at once.
    func renewTwoFactor(for username: String) async throws -> IssuedSecrets {
        let params = try JSONSerialization.data(withJSONObject: [username, ["otp_digits": 6, "interval": 30]] as [Any])
        let answer = try await call(method: "user.renew_2fa_secret", params: params, as: Draft.self)
        guard let uri = answer["twofactor_config"].object?["provisioning_uri"]?.string else { throw NetworkError.decodingError("the new two-factor code is missing") }
        let secret = URLComponents(string: uri)?.queryItems?.first { $0.name == "secret" }?.value
        return IssuedSecrets(title: "Two-Factor Code", items: [("Setup key", secret ?? uri)], qrCode: uri)
    }
}
