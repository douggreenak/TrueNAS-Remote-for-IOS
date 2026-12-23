import SwiftUI

struct NFSShareDetailView: View {
    let id: Int
    @Environment(SharesViewModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var pending: PendingAction?

    private var share: NFSShare? { vm.nfsShares.first { $0.id == id } }

    var body: some View {
        List {
            if let share {
                Section {
                    LabeledContent("Path") { Text(share.path).font(.callout.monospaced()) }
                    LabeledContent("Status", value: share.isLocked ? "Dataset is locked" : share.enabled ? "Enabled" : "Disabled")
                    LabeledContent("Read-only", value: share.readOnly ? "Yes" : "No")
                    if !share.comment.isEmpty { LabeledContent("Comment", value: share.comment) }
                }
                Section("Who May Connect") {
                    if share.networks.isEmpty && share.hosts.isEmpty { Text("Everyone") }
                    ForEach(share.networks + share.hosts, id: \.self) { Text($0).font(.body.monospaced()) }
                }
                Section("Accounts") {
                    LabeledContent("root acts as", value: account(share, "maproot"))
                    LabeledContent("Everyone acts as", value: account(share, "mapall"))
                }
                Section {
                    Button("Edit", systemImage: "pencil") { isEditing = true }.requires("sharing.nfs.update")
                    Button(share.enabled ? "Disable" : "Enable", systemImage: share.enabled ? "pause" : "play") {
                        guard share.enabled else { return setEnabled(true) }
                        pending = PendingAction(title: "Disable Export", target: share.path,
                                                effects: ["Clients that have it mounted lose access."], button: "Disable Export") { setEnabled(false) }
                    }
                    .requires("sharing.nfs.update")
                    DestructiveRow("Delete", systemImage: "trash") {
                        pending = PendingAction(title: "Delete Export", target: share.path,
                                                effects: ["Clients that have it mounted lose access. The files stay."], button: "Delete Export") {
                            Task { await vm.delete("sharing.nfs.delete", id: id, done: "Export deleted") }
                        }
                    }
                    .requires("sharing.nfs.delete")
                }
            }
        }
        .listStyle(.insetGrouped)
        .tightTop()
        .navigationTitle(share.map { ($0.path as NSString).lastPathComponent } ?? "Export")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .accessNotice("sharing.nfs.update")
        .confirmation($pending)
        .sheet(isPresented: $isEditing) { if let share { NFSShareForm(share: share, vm: vm) } }
        .errorAlert(Bindable(vm).errorMessage)
        .onChange(of: share == nil) { _, isGone in if isGone { dismiss() } }
    }

    private func account(_ share: NFSShare, _ kind: String) -> String {
        let names = [share.settings.text("\(kind)_user"), share.settings.text("\(kind)_group")].filter { !$0.isEmpty }
        return names.isEmpty ? (kind == "maproot" ? "nobody" : "Themselves") : names.joined(separator: " : ")
    }

    private func setEnabled(_ on: Bool) {
        Task {
            do { try await vm.save("sharing.nfs", id: id, Draft(["enabled": .bool(on)])) }
            catch { vm.errorMessage = error.localizedDescription }
        }
    }
}

struct NFSShareForm: View {
    let share: NFSShare?
    let vm: SharesViewModel
    @State private var draft: Draft

    init(share: NFSShare?, vm: SharesViewModel) {
        self.share = share
        self.vm = vm
        _draft = State(initialValue: share?.settings ?? Draft([
            "path": .string(""), "comment": .string(""), "enabled": .bool(true), "ro": .bool(false),
            "networks": .array([]), "hosts": .array([]), "security": .array([])]))
    }

    private var changes: Draft { share.map { draft.changes(from: $0.settings) } ?? draft }

    var body: some View {
        ServerForm(title: share == nil ? "New NFS Export" : "Edit Export", submitLabel: share == nil ? "Create" : "Save",
                   shownFields: ["path", "comment", "maproot_user", "maproot_group", "mapall_user", "mapall_group"],
                   canSubmit: !changes.isEmpty && draft.text("path").hasPrefix("/mnt/"), isLong: true) {
            try await vm.save("sharing.nfs", id: share?.id, changes)
        } fields: { errors in
            Section {
                ValidatedField(key: "path", errors: errors) { FolderField(title: "Folder", path: $draft.text("path")) }
                ValidatedField(key: "comment", errors: errors) { TextField("Comment", text: $draft.text("comment")) }
                Toggle("Enabled", isOn: $draft.bool("enabled"))
                Toggle("Read-only", isOn: $draft.bool("ro"))
            }
            StringListSection(title: "Networks", prompt: "192.0.2.0/24", items: $draft.strings("networks"))
            StringListSection(title: "Hosts", prompt: "Name or address", footer: "With no networks and no hosts, everyone may connect.",
                              items: $draft.strings("hosts"))
            Section("root Acts As") {
                account("User", "maproot_user", errors)
                account("Group", "maproot_group", errors)
            }
            Section {
                account("User", "mapall_user", errors)
                account("Group", "mapall_group", errors)
            } header: { Text("Everyone Acts As") } footer: { Text("Use one pair or the other. Without them, root has no special rights and others keep their own.") }
            Section {
                ChoiceToggles(choices: [("SYS", "System"), ("KRB5", "Kerberos"), ("KRB5I", "Kerberos, signed"), ("KRB5P", "Kerberos, encrypted")],
                              chosen: $draft.strings("security"))
                Toggle("Show snapshots", isOn: $draft.bool("expose_snapshots"))
            } header: { Text("Security") } footer: { Text("Uses the service\u{2019}s settings when none is chosen. Kerberos needs NFSv4.") }
        }
    }

    private func account(_ title: String, _ key: String, _ errors: FormErrors) -> some View {
        TextSetting(title: title, key: key, draft: $draft, errors: errors, emptyAsNull: true)
    }
}

struct NFSServiceForm: View {
    var body: some View {
        ConfigForm(title: "NFS Settings", service: "nfs",
                   shownFields: ["servers", "v4_domain", "mountd_port", "rpcstatd_port", "rpclockd_port"]) { $draft, errors in
            Section("Protocols") {
                ChoiceToggles(choices: [("NFSV3", "NFSv3"), ("NFSV4", "NFSv4")], chosen: $draft.strings("protocols"))
                TextSetting(title: "NFSv4 domain", key: "v4_domain", draft: $draft, errors: errors, prompt: "Automatic")
                Toggle("Require Kerberos for NFSv4", isOn: $draft.bool("v4_krb"))
            }
            Section {
                NumberSetting(title: "Threads", key: "servers", draft: $draft, errors: errors)
                Toggle("Allow non-root mounts", isOn: $draft.bool("allow_nonroot"))
                Toggle("Look up groups on the server", isOn: $draft.bool("userd_manage_gids"))
                Toggle("RDMA", isOn: $draft.bool("rdma"))
            } footer: { Text("Looking up groups lets accounts in more than 16 groups use all of them. RDMA needs a suitable network card.") }
            Section("Ports") {
                NumberSetting(title: "mountd", key: "mountd_port", draft: $draft, errors: errors)
                NumberSetting(title: "rpc.statd", key: "rpcstatd_port", draft: $draft, errors: errors)
                NumberSetting(title: "rpc.lockd", key: "rpclockd_port", draft: $draft, errors: errors)
            }
            Section("Logging") {
                Toggle("Log mounts", isOn: $draft.bool("mountd_log"))
                Toggle("Log file locking", isOn: $draft.bool("statd_lockd_log"))
            }
            BindAddressSection(service: "nfs", draft: $draft)
        }
    }
}

/// NFSv3 mounts and NFSv4 clients. The server's list for NFSv3 may hold clients long gone.
struct NFSClientsView: View {
    struct Client: Identifiable {
        let id: String
        let address: String
        let detail: String
    }
    @State private var clients: [Client] = []
    @State private var failures = LoadFailures()

    var body: some View {
        ListState(isEmpty: clients.isEmpty, failures: failures, sections: ["clients"],
                  empty: EmptyText("No NFS Clients", icon: "desktopcomputer.trianglebadge.exclamationmark", detail: "Computers with an export mounted appear here."),
                  refresh: load) {
            List {
                Section { ForEach(clients) { client in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(client.address).font(.body.weight(.medium))
                        Text(client.detail).font(.caption).foregroundStyle(.secondary)
                    }
                } } footer: { Text("NFSv3 clients may stay listed after they have gone.") }
            }
        }
        .tightTop()
        .navigationTitle("NFS Clients")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .task { await load() }
    }

    private func load() async {
        if let value = failures.value("clients", await attempt { try await TrueNASNetworkManager.shared.fetchNFSClients() }) { clients = value }
    }
}

extension TrueNASNetworkManager {
    func fetchNFSClients() async throws -> [NFSClientsView.Client] {
        async let old = call(method: "nfs.get_nfs3_clients", as: [Draft].self)
        async let new = call(method: "nfs.get_nfs4_clients", as: [Draft].self)
        let v3 = try await old.map { json in
            NFSClientsView.Client(id: "3\(json.text("ip"))\(json.text("export"))", address: json.text("ip"), detail: "NFSv3, \(json.text("export"))")
        }
        let v4 = try await new.map { json in
            let info = Draft(json["info"].object ?? [:])
            // "192.0.2.50:871"
            let address = info.text("address")
            let host = address.lastIndex(of: ":").map { String(address[..<$0]) } ?? address
            return NFSClientsView.Client(id: "4\(json.text("id"))", address: host.isEmpty ? "Unknown" : host,
                                         detail: ["NFSv4", info.text("name")].filter { !$0.isEmpty }.joined(separator: ", "))
        }
        return v4 + v3
    }
}
