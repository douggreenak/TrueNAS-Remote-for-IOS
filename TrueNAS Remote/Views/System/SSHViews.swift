import CryptoKit
import SwiftUI

/// A key pair or a connection that uses one, from `keychaincredential.query`.
struct SSHCredential: Identifiable {
    let settings: Draft
    var id: Int64 { settings["id"].int ?? 0 }
    var name: String { settings.text("name") }
    var isKeyPair: Bool { settings.text("type") == "SSH_KEY_PAIR" }
    /// Empty when the account may not see secrets.
    var attributes: Draft { Draft(settings["attributes"].object ?? [:]) }

    static func all() async throws -> [SSHCredential] {
        try await TrueNASNetworkManager.shared.call(method: "keychaincredential.query", as: [Draft].self).map(SSHCredential.init)
    }
    static func connections() async -> [(id: Int64, title: String)] {
        ((await optional("the SSH connections") { try await all() }) ?? []).filter { !$0.isKeyPair }.map { ($0.id, $0.name) }
    }

    /// One line per host key, such as "ed25519 SHA256:…", as ssh itself shows them.
    static func fingerprints(of keys: String) -> [String] {
        keys.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ")
            guard let at = parts.firstIndex(where: { $0.hasPrefix("ssh-") || $0.hasPrefix("ecdsa-") }), parts.count > at + 1,
                  let key = Data(base64Encoded: String(parts[at + 1])) else { return nil }
            let hash = Data(SHA256.hash(data: key)).base64EncodedString().trimmingCharacters(in: CharacterSet(charactersIn: "="))
            return "\(parts[at].replacingOccurrences(of: "ssh-", with: "")) SHA256:\(hash)"
        }
    }
}

struct SSHView: View {
    @State private var credentials: [SSHCredential] = []
    @State private var failures = LoadFailures()
    @State private var sheet: Sheet?
    @State private var pending: PendingAction?
    @State private var problem: String?

    private enum Sheet: Identifiable {
        case connect, connection(SSHCredential), newKey, key(SSHCredential)
        var id: Int64 {
            switch self {
            case .connect: -1
            case .newKey: -2
            case .connection(let item), .key(let item): item.id
            }
        }
    }

    var body: some View {
        let keys = credentials.filter(\.isKeyPair)
        let connections = credentials.filter { !$0.isKeyPair }
        ListState(isEmpty: !failures.loaded.contains("SSH connections"), failures: failures, sections: ["SSH connections"], empty: EmptyText("No SSH Connections", icon: "terminal", detail: ""), refresh: load) {
            List {
                Section {
                    ForEach(connections) { item in
                        row(item, "\(item.attributes.text("username"))@\(item.attributes.text("host"))", icon: "terminal") { sheet = .connection(item) }
                    }
                    Button("Add Connection", systemImage: "plus") { sheet = .connect }.requires("keychaincredential.setup_ssh_connection")
                } header: { Text("Connections") } footer: { Text("Replication and rsync use these to reach other servers.") }
                Section {
                    ForEach(keys) { item in row(item, "", icon: "key") { sheet = .key(item) } }
                    Button("Add Key Pair", systemImage: "plus") { sheet = .newKey }.requires("keychaincredential.create")
                } header: { Text("Key Pairs") }
            }
        }
        .confirmation($pending)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .connect:              SSHSetupForm(keys: keys, saved: load)
            case .connection(let item): SSHConnectionForm(connection: item, keys: keys, saved: load)
            case .newKey:               SSHKeyForm(key: nil, saved: load)
            case .key(let item):        SSHKeyForm(key: item, saved: load)
            }
        }
        .errorAlert($problem)
        .task { await load() }
    }

    private func row(_ item: SSHCredential, _ detail: String, icon: String, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(.tint).frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).font(.body.weight(.medium)).foregroundStyle(Color.primary)
                    if detail.count > 1 { Text(detail).font(.caption).foregroundStyle(Color.secondary) }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .requires("keychaincredential.update")
        .swipeActions { deletion(of: item) }
        .contextMenu { deletion(of: item) }
    }

    private func deletion(of item: SSHCredential) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) { Task { await confirmDeletion(of: item) } }.requires("keychaincredential.delete")
    }

    private func load() async {
        if let value = failures.value("SSH connections", await attempt { try await SSHCredential.all() }) { credentials = value }
    }

    private func confirmDeletion(of item: SSHCredential) async {
        struct User: Decodable { let title: String; let unbindMethod: String }
        let network = TrueNASNetworkManager.shared
        do {
            let users = try await network.call(method: "keychaincredential.used_by", params: JSONSerialization.data(withJSONObject: [item.id]), as: [User].self)
            pending = PendingAction(title: item.isKeyPair ? "Delete Key Pair" : "Delete Connection", target: item.name,
                                    effects: users.isEmpty ? ["Nothing uses it."] : users.map { "\($0.title) is \($0.unbindMethod == "delete" ? "deleted" : "turned off")." },
                                    button: "Delete") {
                Task {
                    do {
                        try await network.send("keychaincredential.delete", [item.id, ["cascade": !users.isEmpty]])
                        Notices.shared.show("\(item.name) deleted")
                    } catch { problem = error.localizedDescription }
                    await load()
                }
            }
        } catch { problem = error.localizedDescription }
    }
}

/// Reads the other server's keys, so that they can be compared before they are trusted.
private struct HostKeySection: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var isLooking = false
    @State private var problem: String?

    var body: some View {
        Section {
            ForEach(SSHCredential.fingerprints(of: draft.text("remote_host_key")), id: \.self) { Text($0).font(.caption.monospaced()).textSelection(.enabled) }
            ValidatedField(key: "remote_host_key", errors: errors) {
                Button(isLooking ? "Connecting\u{2026}" : draft.text("remote_host_key").isEmpty ? "Get Host Key" : "Get It Again", systemImage: "key.viewfinder") { Task { await look() } }
                    .disabled(isLooking || draft.text("host").isEmpty)
            }
        } header: { Text("Host Key") } footer: {
            if let problem { Text(problem).foregroundStyle(.red) } else { Text("Compare the fingerprint with the one the other server shows, to be sure it is the right one.") }
        }
    }

    private func look() async {
        isLooking = true
        defer { isLooking = false }
        do {
            let params = try JSONSerialization.data(withJSONObject: [["host": draft.text("host"), "port": draft["port"].int ?? 22] as [String: Any]])
            draft["remote_host_key"] = .string(try await TrueNASNetworkManager.shared.call(method: "keychaincredential.remote_ssh_host_key_scan", params: params, as: String.self))
            problem = nil
        } catch { problem = error.localizedDescription }
    }
}

/// What the setup form sends.
struct SSHSetup {
    var name = ""
    var isAutomatic = true
    /// nil makes a new key.
    var key: Int64?
    var automatic = Draft(["url": .string("https://"), "verify_ssl": .bool(true), "admin_username": .string("truenas_admin"), "password": .string(""),
                           "otp_token": .null, "username": .string("root"), "sudo": .bool(false)])
    var manual = Draft(["host": .string(""), "port": .int(22), "username": .string("root"), "remote_host_key": .string(""), "connect_timeout": .int(10)])

    var isComplete: Bool {
        guard !name.isEmpty else { return false }
        if isAutomatic {
            return URL(string: automatic.text("url"))?.host()?.isEmpty == false && !automatic.text("password").isEmpty
                && !automatic.text("admin_username").isEmpty && !automatic.text("username").isEmpty
        }
        return !manual.text("host").isEmpty && !manual.text("username").isEmpty && !manual.text("remote_host_key").isEmpty
    }

    var parameters: Draft {
        var sent = Draft(["connection_name": .string(name), "setup_type": .string(isAutomatic ? "SEMI-AUTOMATIC" : "MANUAL")])
        sent["private_key"] = .object(key.map { ["generate_key": .bool(false), "existing_key_id": .int($0)] }
                                      ?? ["generate_key": .bool(true), "name": .string("\(name) Key")])
        sent[isAutomatic ? "semi_automatic_setup" : "manual_setup"] = .object((isAutomatic ? automatic : manual).values)
        return sent
    }
}

private struct SSHSetupForm: View {
    let keys: [SSHCredential]
    let saved: () async -> Void
    @State private var setup = SSHSetup()

    var body: some View {
        ServerForm(title: "New SSH Connection", submitLabel: "Create",
                   shownFields: ["connection_name", "url", "admin_username", "password", "otp_token", "host", "port", "username", "remote_host_key"],
                   canSubmit: setup.isComplete, isLong: true) {
            try await TrueNASNetworkManager.shared.create("keychaincredential.setup_ssh_connection", setup.parameters)
            Notices.shared.show("Connection created")
            await saved()
        } fields: { errors in
            Section {
                ValidatedField(key: "connection_name", errors: errors) {
                    TextField("Name", text: $setup.name).autocorrectionDisabled().accessibilityIdentifier("connectionName")
                }
                Picker("Other server", selection: $setup.isAutomatic) { Text("TrueNAS").tag(true); Text("Something else").tag(false) }
                Picker("Key", selection: $setup.key) {
                    Text("Make a new one").tag(Int64?.none)
                    ForEach(keys) { Text($0.name).tag(Optional($0.id)) }
                }
            } footer: {
                if !setup.isAutomatic { Text("Add the public key to the other server yourself, in the user\u{2019}s authorized_keys file.") }
            }
            if setup.isAutomatic {
                Section {
                    TextSetting(title: "Address", key: "url", draft: $setup.automatic, errors: errors, prompt: "https://nas.example.com")
                    Toggle("Check its certificate", isOn: $setup.automatic.bool("verify_ssl"))
                    TextSetting(title: "Administrator", key: "admin_username", draft: $setup.automatic, errors: errors, prompt: "Required")
                    ValidatedField(key: "password", errors: errors) { SecretField("Password", text: $setup.automatic.text("password")) }
                    TextSetting(title: "Two-factor code", key: "otp_token", draft: $setup.automatic, errors: errors, prompt: "If it asks for one", emptyAsNull: true)
                } header: { Text("Sign In Once") } footer: { Text("Used to give the other server the key. It is not kept.") }
                Section {
                    TextSetting(title: "Connect as", key: "username", draft: $setup.automatic, errors: errors, prompt: "Required")
                    if setup.automatic.text("username") != "root" { Toggle("Let it use ZFS with sudo", isOn: $setup.automatic.bool("sudo")) }
                } footer: { if setup.automatic.bool("sudo") { Text("Replication needs this when the user is not root.") } }
            } else {
                Section {
                    TextSetting(title: "Host", key: "host", draft: $setup.manual, errors: errors, prompt: "Required")
                    NumberSetting(title: "Port", key: "port", draft: $setup.manual, errors: errors, prompt: "22")
                    TextSetting(title: "Username", key: "username", draft: $setup.manual, errors: errors, prompt: "Required")
                }
                HostKeySection(draft: $setup.manual, errors: errors)
            }
        }
        // A key read from one host must not be trusted for another.
        .onChange(of: setup.manual.text("host")) { setup.manual["remote_host_key"] = .string("") }
        .onChange(of: setup.manual["port"]) { setup.manual["remote_host_key"] = .string("") }
    }
}

private struct SSHConnectionForm: View {
    let connection: SSHCredential
    let keys: [SSHCredential]
    let saved: () async -> Void
    @State private var name: String
    @State private var attributes: Draft

    init(connection: SSHCredential, keys: [SSHCredential], saved: @escaping () async -> Void) {
        self.connection = connection
        self.keys = keys
        self.saved = saved
        _name = State(initialValue: connection.name)
        _attributes = State(initialValue: connection.attributes)
    }

    var body: some View {
        ServerForm(title: "SSH Connection", submitLabel: "Save", shownFields: ["name", "host", "port", "username", "remote_host_key", "connect_timeout"],
                   canSubmit: (name != connection.name || attributes != connection.attributes) && !name.isEmpty && !attributes.text("host").isEmpty
                       && !attributes.text("remote_host_key").isEmpty, isLong: true) {
            var changes = Draft(["name": .string(name)])
            if attributes != connection.attributes { changes["attributes"] = .object(attributes.values) }
            try await TrueNASNetworkManager.shared.update("keychaincredential.update", id: Int(connection.id), changes)
            Notices.shared.show("Changes saved")
            await saved()
        } fields: { errors in
            Section {
                ValidatedField(key: "name", errors: errors) { TextField("Name", text: $name).autocorrectionDisabled() }
                TextSetting(title: "Host", key: "host", draft: $attributes, errors: errors, prompt: "Required")
                NumberSetting(title: "Port", key: "port", draft: $attributes, errors: errors, prompt: "22")
                TextSetting(title: "Username", key: "username", draft: $attributes, errors: errors, prompt: "Required")
                ReferencePicker(title: "Key", key: "private_key", draft: $attributes, options: keys.map { ($0.id, $0.name) })
                NumberSetting(title: "Timeout (seconds)", key: "connect_timeout", draft: $attributes, errors: errors, prompt: "10")
            }
            HostKeySection(draft: $attributes, errors: errors)
        }
        .onChange(of: attributes.text("host")) { attributes["remote_host_key"] = .string("") }
        .onChange(of: attributes["port"]) { attributes["remote_host_key"] = .string("") }
    }
}

private struct SSHKeyForm: View {
    let key: SSHCredential?
    let saved: () async -> Void
    @State private var name: String
    @State private var isGenerated = true
    @State private var privateKey = ""

    init(key: SSHCredential?, saved: @escaping () async -> Void) {
        self.key = key
        self.saved = saved
        _name = State(initialValue: key?.name ?? "")
    }

    var body: some View {
        ServerForm(title: key == nil ? "New Key Pair" : "Key Pair", submitLabel: key == nil ? "Create" : "Save", shownFields: ["name", "private_key", "public_key"],
                   canSubmit: !name.isEmpty && (key == nil ? isGenerated || !privateKey.isEmpty : name != key?.name), isLong: key != nil) {
            let network = TrueNASNetworkManager.shared
            if let key {
                try await network.update("keychaincredential.update", id: Int(key.id), Draft(["name": .string(name)]))
            } else {
                let attributes = isGenerated ? try await network.fetchDraft("keychaincredential.generate_ssh_key_pair").values : ["private_key": .string(privateKey)]
                try await network.create("keychaincredential.create", Draft(["name": .string(name), "type": .string("SSH_KEY_PAIR"), "attributes": .object(attributes)]))
            }
            Notices.shared.show(key == nil ? "Key pair created" : "Changes saved")
            await saved()
        } fields: { errors in
            Section {
                ValidatedField(key: "name", errors: errors) { TextField("Name", text: $name).autocorrectionDisabled().accessibilityIdentifier("keyName") }
                if key == nil { Toggle("Make a new key", isOn: $isGenerated) }
            }
            if key == nil, !isGenerated {
                Section("Private Key") {
                    ValidatedField(key: "private_key", errors: errors) {
                        TextField("Paste it here", text: $privateKey, axis: .vertical)
                            .font(.caption.monospaced()).lineLimit(4...12).autocorrectionDisabled().textInputAutocapitalization(.never)
                    }
                }
            }
            if let text = key?.attributes["public_key"].string {
                Section {
                    Text(text).font(.caption.monospaced()).textSelection(.enabled)
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = text; Notices.shared.show("Public key copied") }
                } header: { Text("Public Key") } footer: { Text("Safe to share. Other servers need it to let this one in.") }
            }
        }
    }
}
