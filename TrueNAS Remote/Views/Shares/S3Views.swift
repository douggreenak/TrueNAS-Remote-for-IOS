import SwiftUI

extension ObjectType {
    static let s3Bucket = ObjectType(
        service: "sharing.s3", name: "Bucket", plural: "S3 buckets", icon: "archivebox",
        explanation: "Storage for programs that speak S3.",
        shownFields: ["name", "dataset", "owner", "versioning", "object_lock", "object_lock_default_mode", "object_lock_default_days", "permissions_model"],
        blank: Draft(["name": .string(""), "dataset": .null, "layout": .string("BUCKET"), "enabled": .bool(true), "owner": .string(""), "grants": .array([]),
                      "permissions_model": .string("S3"), "versioning": .string("OFF"), "object_lock": .bool(false),
                      "object_lock_default_mode": .null, "object_lock_default_days": .null]),
        title: { $0.text("name") },
        detail: { bucket in
            [bucket.text("dataset"), "owned by \(bucket.text("owner"))", bucket.bool("locked") ? "locked" : bucket.bool("enabled") ? "" : "disabled"]
                .filter { !$0.isEmpty }.joined(separator: ", ")
        },
        isValid: { $0.text("name").wholeMatch(of: /[a-z0-9][a-z0-9.\-]+[a-z0-9]/) != nil && !$0.text("owner").isEmpty },
        prepare: { S3Grants.withoutNames($0, key: "grants") },
        deletionEffects: { ["Programs can no longer use the bucket.", "The dataset \($0.text("dataset")) and its files stay."] })

    static let s3Key = ObjectType(
        service: "s3.accesskey", name: "Access Key", plural: "Access Keys", icon: "key",
        explanation: "Programs sign in with these. The secret is shown only when a key is made.",
        shownFields: ["name", "username", "expires_at", "manage_buckets"],
        blank: Draft(["name": .string(""), "username": .string(""), "enabled": .bool(true), "expires_at": .null, "manage_buckets": .bool(false)]),
        title: { $0.text("name") },
        detail: { key in
            let status = ["DISABLED": "disabled", "EXPIRED": "expired", "USER_MISSING": "account is gone", "SECRET_LOST": "needs a new secret"][key.text("status")]
            return [key.text("username"), key.text("access_key"), status ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        },
        isValid: { !$0.text("name").isEmpty && !$0.text("username").isEmpty },
        deletionEffects: { _ in ["Programs that use it can no longer sign in."] },
        secrets: { key in
            key["secret"].string.map { IssuedSecrets(title: "Access Key", items: [("Access key ID", key.text("access_key")), ("Secret key", $0)]) }
        })
}

// MARK: - Who may use a bucket

enum S3Grants {
    /// The server reports the name of each grant but does not take it back.
    static func withoutNames(_ draft: Draft, key: String) -> Draft {
        guard let grants = draft[key].array else { return draft }
        var draft = draft
        draft[key] = .array(grants.map { grant in
            var grant = grant.object ?? [:]
            grant["name"] = nil
            return .object(grant)
        })
        return draft
    }
}

struct S3GrantsSection: View {
    let title: String
    let footer: String
    let key: String
    @Binding var draft: Draft
    @State private var users: [TrueNASUser] = []
    @State private var groups: [TrueNASGroup] = []

    var body: some View {
        let grants = draft[key].array ?? []
        Section {
            ForEach(Array(grants.enumerated()), id: \.offset) { index, value in
                let grant = value.object ?? [:]
                HStack {
                    Label(name(of: grant), systemImage: grant["principal_type"]?.string == "USER" ? "person" : grant["principal_type"]?.string == "GROUP" ? "person.2" : "globe")
                    Spacer()
                    Picker("Access", selection: Binding(get: { grant["access"]?.string ?? "" }, set: { access in
                        var all = grants, changed = grant
                        changed["access"] = .string(access)
                        all[index] = .object(changed)
                        draft[key] = .array(all)
                    })) {
                        Text("Read").tag("READONLY"); Text("Write").tag("WRITEONLY"); Text("Read and write").tag("READWRITE"); Text("Deny").tag("DENY")
                    }
                    .labelsHidden()
                }
            }
            .onDelete { var all = grants; all.remove(atOffsets: $0); draft[key] = .array(all) }
            RowMenu("Add", systemImage: "plus") {
                Button("Everyone with a key") { add("EVERYONE", nil, "") }
                Menu("Person") { ForEach(users.filter { !$0.builtIn }) { user in Button(user.username) { add("USER", user.id, user.username) } } }
                Menu("Group") { ForEach(groups.filter { !$0.builtIn }) { group in Button(group.name) { add("GROUP", group.id, group.name) } } }
            }
        } header: { Text(title) } footer: { Text(footer) }
        .task {
            users = (await optional("the users") { try await TrueNASNetworkManager.shared.fetchUsers() }) ?? []
            groups = (await optional("the groups") { try await TrueNASNetworkManager.shared.fetchGroups() }) ?? []
        }
    }

    private func name(of grant: [String: JSONValue]) -> String {
        if grant["principal_type"]?.string == "EVERYONE" { return "Everyone" }
        return grant["name"]?.string ?? grant["xid"]?.int.map { "ID \($0)" } ?? "Unknown"
    }

    private func add(_ type: String, _ id: Int?, _ name: String) {
        let xid = id.map { JSONValue.int(Int64($0)) } ?? .null
        let exists = (draft[key].array ?? []).contains { $0.object?["principal_type"] == .string(type) && ($0.object?["xid"] ?? .null) == xid }
        guard !exists else { return }
        draft[key] = .array((draft[key].array ?? []) + [.object(["principal_type": .string(type), "xid": xid, "access": .string("READONLY"), "name": .string(name)])])
    }
}

// MARK: - Forms

/// Picks an account, by default other than root, which S3 refuses.
struct AccountPicker: View {
    let title: String
    let key: String
    @Binding var draft: Draft
    var include: (TrueNASUser) -> Bool = { $0.id != 0 && !$0.builtIn }
    @State private var names: [String] = []

    var body: some View {
        let current = draft.text(key)
        Picker(title, selection: $draft.text(key)) {
            if current.isEmpty { Text("Choose").tag("") }
            ForEach(names + (current.isEmpty || names.contains(current) ? [] : [current]), id: \.self) { Text($0).tag($0) }
        }
        .task { names = ((await optional("the users") { try await TrueNASNetworkManager.shared.fetchUsers() }) ?? []).filter(include).map(\.username).sorted() }
    }
}

struct S3BucketFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var datasets: [String] = []

    init(draft: Binding<Draft>, errors: FormErrors) {
        _draft = draft
        self.errors = errors
        _first = State(initialValue: draft.wrappedValue)
    }
    /// As it was when the form opened: some choices cannot be undone once saved.
    @State private var first: Draft
    private var exists: Bool { first.has("id") }

    var body: some View {
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            ValidatedField(key: "owner", errors: errors) { AccountPicker(title: "Owner", key: "owner", draft: $draft) }
            Toggle("Enabled", isOn: $draft.bool("enabled"))
        } footer: { Text("Names have 3 or more lowercase letters, digits, dots and dashes.") }
        .task { datasets = Dataset.unlockedNames(in: (await optional("the datasets") { try await TrueNASNetworkManager.shared.fetchDatasets() }) ?? [], of: .filesystem) }
        Section {
            ValidatedField(key: "dataset", errors: errors) {
                if exists {
                    LabeledContent("Dataset", value: draft.text("dataset"))
                } else {
                    Picker("Dataset", selection: $draft.text("dataset", emptyAsNull: true)) {
                        Text("New").tag("")
                        ForEach(datasets, id: \.self) { Text($0).tag($0) }
                    }
                }
            }
            if !exists {
                Picker("Contents", selection: $draft.text("layout")) { Text("New bucket").tag("BUCKET"); Text("Existing files, read-only").tag("DATASET") }
            }
        } footer: { if !exists { Text("New datasets go where the S3 settings say. Choose a dataset if none is set there.") } }
        S3GrantsSection(title: "Access", footer: "The owner always has access. Deny outranks everything else.", key: "grants", draft: $draft)
        if draft.text("layout") != "DATASET" {
            Section {
                ValidatedField(key: "versioning", errors: errors) {
                    Picker("Old versions", selection: $draft.text("versioning")) {
                        if first.text("versioning") == "OFF" { Text("Not kept").tag("OFF") }
                        Text("Kept").tag("ENABLED")
                        Text("Paused").tag("SUSPENDED")
                    }
                }
                ValidatedField(key: "object_lock", errors: errors) {
                    Toggle("Object lock", isOn: $draft.bool("object_lock")).disabled(exists && first.bool("object_lock"))
                }
                if draft.bool("object_lock") {
                    ValidatedField(key: "object_lock_default_mode", errors: errors) {
                        Picker("Lock new objects", selection: $draft.text("object_lock_default_mode", emptyAsNull: true)) {
                            Text("Only when asked").tag(""); Text("Administrators can undo").tag("GOVERNANCE"); Text("Nobody can undo").tag("COMPLIANCE")
                        }
                    }
                    if draft["object_lock_default_mode"].string != nil {
                        NumberSetting(title: "For days", key: "object_lock_default_days", draft: $draft, errors: errors, prompt: "Required")
                    }
                }
            } header: { Text("Protection") } footer: { Text("Neither can be turned off again. Object lock needs old versions to be kept.") }
            .onChange(of: draft.bool("object_lock")) { _, on in if on { draft["versioning"] = .string("ENABLED") } }
            .onChange(of: draft["object_lock_default_mode"]) { _, mode in if mode == .null { draft["object_lock_default_days"] = .null } }
        }
        Section {
            ValidatedField(key: "permissions_model", errors: errors) {
                Toggle("Share the files another way too", isOn: Binding(get: { draft.text("permissions_model") == "MULTIPROTOCOL" },
                                                                         set: { draft["permissions_model"] = .string($0 ? "MULTIPROTOCOL" : "S3") }))
            }
        } footer: { Text("For files that are also on an SMB or NFS share. Not possible with object lock.") }
    }
}

struct S3KeyFields: View {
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
                else { AccountPicker(title: "Account", key: "username", draft: $draft) }
            }
            if exists { LabeledContent("Access key ID") { Text(draft.text("access_key")).font(.caption.monospaced()).textSelection(.enabled) } }
            Toggle("Enabled", isOn: $draft.bool("enabled"))
        } footer: { Text("The key can do what the account can.") }
        Section {
            ValidatedField(key: "expires_at", errors: errors) { ExpirySetting(key: "expires_at", draft: $draft) }
            ValidatedField(key: "manage_buckets", errors: errors) { Toggle("Can create and delete buckets", isOn: $draft.bool("manage_buckets")) }
        }
        if exists {
            Section { Toggle("Make a new secret", isOn: $draft.bool("rotate")) }
            footer: { Text("Programs that use the key stop working until you give them the new secret.") }
        }
    }
}

struct S3ServiceForm: View {
    var body: some View {
        ConfigForm(title: "S3 Settings", service: "s3", shownFields: ["certificate", "region", "managed_root_dataset"],
                   prepare: { S3Grants.withoutNames($0, key: "global_grants") }) { $draft, errors in
            S3ServiceFields(draft: $draft, errors: errors)
        }
    }
}

private struct S3ServiceFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var addresses: [String] = []
    @State private var certificates: [Certificate] = []
    @State private var datasets: [String] = []

    var body: some View {
        let listeners = draft["listeners"].array ?? []
        ForEach(listeners.indices, id: \.self) { index in
            Section(index == 0 ? "Addresses" : "") {
                let listener = listener(index)
                let current = listener.wrappedValue.text("address")
                Picker("Address", selection: listener.text("address")) {
                    ForEach(addresses + (addresses.contains(current) ? [] : [current]), id: \.self) { Text($0 == "0.0.0.0" ? "Every IPv4 address" : $0 == "::" ? "Every IPv6 address" : $0).tag($0) }
                }
                NumberSetting(title: "Port", key: "port", draft: listener, errors: FormErrors(), prompt: "9000")
                Toggle("Encrypted (HTTPS)", isOn: listener.bool("tls"))
                DestructiveRow("Remove", systemImage: "minus.circle") { var all = listeners; all.remove(at: index); draft["listeners"] = .array(all) }
            }
        }
        Section {
            Button("Add Address", systemImage: "plus") {
                draft["listeners"] = .array(listeners + [.object(["address": .string(addresses.first ?? "0.0.0.0"), "port": .int(9000), "tls": .bool(false)])])
            }
        } footer: { if listeners.isEmpty { Text("Programs cannot connect until you add an address.") } }
        .task {
            let network = TrueNASNetworkManager.shared
            addresses = (await optional("the addresses") { try await network.fetchDraft("s3.bindip_choices") })?.values.keys.sorted() ?? []
            certificates = (await optional("the certificates") { try await network.fetchCertificates() }) ?? []
            datasets = Dataset.unlockedNames(in: (await optional("the datasets") { try await network.fetchDatasets() }) ?? [], of: .filesystem)
        }
        Section {
            ValidatedField(key: "certificate", errors: errors) {
                ReferencePicker(title: "Certificate", key: "certificate", draft: $draft, options: certificates.map { (Int64($0.id), $0.name) }, none: "Same as the web interface")
            }
            TextSetting(title: "Region", key: "region", draft: $draft, errors: errors)
            ValidatedField(key: "managed_root_dataset", errors: errors) {
                let current = draft.text("managed_root_dataset")
                Picker("New buckets go in", selection: $draft.text("managed_root_dataset")) {
                    Text("Not set").tag("")
                    ForEach(datasets + (current.isEmpty || datasets.contains(current) ? [] : [current]), id: \.self) { Text($0).tag($0) }
                }
            }
            Picker("Log", selection: $draft.text("log_level")) {
                ForEach(["ERROR", "WARNING", "NOTICE", "INFO", "DEBUG"], id: \.self) { Text($0.capitalized).tag($0) }
            }
        }
        S3GrantsSection(title: "Access to Every Bucket", footer: "Adds to the access each bucket gives.", key: "global_grants", draft: $draft)
    }

    private func listener(_ index: Int) -> Binding<Draft> {
        Binding(get: { let all = draft["listeners"].array ?? []; return index < all.count ? Draft(all[index].object ?? [:]) : Draft() },
                set: { new in
                    var all = draft["listeners"].array ?? []
                    guard index < all.count else { return }
                    all[index] = .object(new.values)
                    draft["listeners"] = .array(all)
                })
    }
}
