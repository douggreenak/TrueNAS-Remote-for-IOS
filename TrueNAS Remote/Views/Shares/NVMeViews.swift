import SwiftUI

extension ObjectType {
    static let nvmeSubsystem = ObjectType(
        service: "nvmet.subsys", name: "Subsystem", plural: "Subsystems", icon: "memorychip", shownFields: ["name", "subnqn"],
        blank: Draft(["name": .string(""), "subnqn": .null, "allow_any_host": .bool(false)]),
        title: { $0.text("name") }, isValid: { !$0.text("name").isEmpty })

    /// `blank` still needs the `subsys_id` it is for.
    static func nvmeNamespace(in subsystem: Int64) -> ObjectType {
        ObjectType(
            service: "nvmet.namespace", name: "Namespace", plural: "Namespaces", icon: "internaldrive",
            shownFields: ["nsid", "device_path", "filesize"],
            blank: Draft(["subsys_id": .int(subsystem), "device_type": .string("ZVOL"), "device_path": .string(""), "enabled": .bool(true)]),
            title: { "Namespace \($0.text("nsid"))" },
            isValid: { $0.text("device_path").hasPrefix($0.text("device_type") == "FILE" ? "/mnt/" : "zvol/") },
            prepare: { draft in
                // The size belongs to files only.
                var draft = draft
                if draft.text("device_type") == "ZVOL" { draft.values["filesize"] = nil }
                return draft
            })
    }

    static let nvmePort = ObjectType(
        service: "nvmet.port", name: "Port", plural: "Ports", icon: "network",
        explanation: "The addresses subsystems can be reached at.", shownFields: ["addr_traddr", "addr_trsvcid", "addr_trtype"],
        blank: Draft(["addr_trtype": .string("TCP"), "addr_traddr": .string(""), "addr_trsvcid": .int(4420), "enabled": .bool(true)]),
        title: { port in
            let address = port.text("addr_traddr") == "0.0.0.0" ? "Every IPv4 address" : port.text("addr_traddr") == "::" ? "Every IPv6 address" : port.text("addr_traddr")
            return port["addr_trsvcid"] == .null ? address : "\(address), port \(port.text("addr_trsvcid"))"
        },
        detail: { $0.text("addr_trtype") + ($0.bool("enabled") ? "" : ", disabled") },
        isValid: { !$0.text("addr_traddr").isEmpty },
        deletionEffects: { _ in ["Nothing can connect through it any more. A port in use has to be removed from its subsystems first."] })

    static let nvmeHost = ObjectType(
        service: "nvmet.host", name: "Host", plural: "Hosts", icon: "desktopcomputer",
        explanation: "Computers that subsystems can let in, by their NVMe name (NQN).",
        shownFields: ["hostnqn", "dhchap_key", "dhchap_ctrl_key"],
        blank: Draft(["hostnqn": .string(""), "dhchap_key": .null, "dhchap_ctrl_key": .null, "dhchap_dhgroup": .null, "dhchap_hash": .string("SHA-256")]),
        title: { $0.text("hostnqn") },
        detail: { [$0.text("description"), $0["dhchap_key"].string == nil ? "no sign-in" : "signs in with a key"].filter { !$0.isEmpty }.joined(separator: ", ") },
        isValid: { !$0.text("hostnqn").isEmpty },
        deletionEffects: { _ in ["The computer can no longer connect with this entry. A host in use has to be removed from its subsystems first."] })
}

// MARK: - Fields

struct NVMeSubsystemFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    var body: some View {
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            TextSetting(title: "NQN", key: "subnqn", draft: $draft, errors: errors, prompt: "Automatic", emptyAsNull: true)
        }
        Section { Toggle("Let any host connect", isOn: $draft.bool("allow_any_host")) }
        footer: { Text("When off, only the hosts you add to the subsystem may connect.") }
    }
}

struct NVMeNamespaceFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var volumes: [String] = []
    /// The server refuses to move a namespace that is in use.
    @State private var isFixed: Bool

    init(draft: Binding<Draft>, errors: FormErrors) {
        _draft = draft
        self.errors = errors
        _isFixed = State(initialValue: draft.wrappedValue.has("id") && draft.wrappedValue.bool("enabled"))
    }

    var body: some View {
        Section {
            Picker("Stored in", selection: Binding(get: { draft.text("device_type") }, set: { draft["device_type"] = .string($0); draft["device_path"] = .string("") })) {
                Text("Zvol").tag("ZVOL"); Text("File").tag("FILE")
            }
            .disabled(isFixed)
            ValidatedField(key: "device_path", errors: errors) {
                if draft.text("device_type") == "FILE" {
                    FolderField(title: "/mnt/pool/file", path: $draft.text("device_path"))
                } else {
                    let current = draft.text("device_path")
                    Picker("Zvol", selection: $draft.text("device_path")) {
                        if current.isEmpty { Text("Choose").tag("") }
                        ForEach(volumes + (current.isEmpty || volumes.contains(current) ? [] : [current]), id: \.self) {
                            Text($0.replacingOccurrences(of: "zvol/", with: "")).tag($0)
                        }
                    }
                }
            }
            .disabled(isFixed)
            if draft.text("device_type") == "FILE" {
                ValidatedField(key: "filesize", errors: errors) {
                    LabeledContent("Size (GiB)") {
                        TextField("Existing file", value: gibibytes, format: .number).multilineTextAlignment(.trailing).keyboardType(.numberPad)
                    }
                }
            }
        } footer: {
            Text(isFixed ? "Disable the namespace and save before moving it elsewhere."
                 : draft.text("device_type") == "FILE" ? "Add a file name to the folder. A file can be enlarged but not shrunk." : "Create a zvol under Datasets first if none is listed.")
        }
        .task { volumes = Dataset.unlockedNames(in: (await optional("the volumes") { try await TrueNASNetworkManager.shared.fetchDatasets() }) ?? [], of: .volume).map { "zvol/\($0)" } }
        Section {
            NumberSetting(title: "Number", key: "nsid", draft: $draft, errors: errors, prompt: "Automatic").disabled(isFixed)
            Toggle("Enabled", isOn: $draft.bool("enabled"))
        }
    }

    private var gibibytes: Binding<Int?> {
        Binding(get: { draft["filesize"].int.map { Int($0 >> 30) } }, set: { draft["filesize"] = $0.map { .int(Int64($0) << 30) } ?? .null })
    }
}

struct NVMePortFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var addresses: [String] = []
    @State private var isFixed: Bool

    init(draft: Binding<Draft>, errors: FormErrors) {
        _draft = draft
        self.errors = errors
        _isFixed = State(initialValue: draft.wrappedValue.has("id") && draft.wrappedValue.bool("enabled"))
    }

    var body: some View {
        let current = draft.text("addr_traddr")
        Section {
            ValidatedField(key: "addr_trtype", errors: errors) {
                Picker("Transport", selection: $draft.text("addr_trtype")) {
                    Text("TCP").tag("TCP"); Text("RDMA").tag("RDMA")
                    if draft.text("addr_trtype") == "FC" { Text("Fibre Channel").tag("FC") }
                }
            }
            ValidatedField(key: "addr_traddr", errors: errors) {
                Picker("Address", selection: $draft.text("addr_traddr")) {
                    if current.isEmpty { Text("Choose").tag("") }
                    ForEach(addresses + (current.isEmpty || addresses.contains(current) ? [] : [current]), id: \.self) {
                        Text($0 == "0.0.0.0" ? "Every IPv4 address" : $0 == "::" ? "Every IPv6 address" : $0).tag($0)
                    }
                }
            }
            NumberSetting(title: "Port", key: "addr_trsvcid", draft: $draft, errors: errors, prompt: "4420")
        } footer: { Text(isFixed ? "Disable the port and save before changing its address." : "RDMA needs a suitable network card.") }
        .task(id: draft.text("addr_trtype")) {
            let params = try? JSONSerialization.data(withJSONObject: [draft.text("addr_trtype")])
            addresses = (await optional("the addresses") { try await TrueNASNetworkManager.shared.call(method: "nvmet.port.transport_address_choices", params: params, as: Draft.self) })?.values.keys.sorted() ?? []
        }
        .disabled(isFixed || draft.text("addr_trtype") == "FC")
        Section { Toggle("Enabled", isOn: $draft.bool("enabled")) }
    }
}

struct NVMeHostFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var problem: String?

    var body: some View {
        Section {
            ValidatedField(key: "hostnqn", errors: errors) {
                TextField("nqn.2014-08.org.nvmexpress:uuid:\u{2026}", text: $draft.text("hostnqn"), axis: .vertical)
                    .font(.callout.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("hostNQN")
            }
            // 25.10 has no descriptions.
            if draft.has("description") { TextField("Description", text: $draft.text("description")) }
        } header: { Text("NQN") } footer: { Text("On Linux it is in /etc/nvme/hostnqn.") }
        key("Host Key", "dhchap_key", footer: "Optional. The computer must give this key to connect, so copy it there.")
        if draft["dhchap_key"].string != nil {
            key("Server Key", "dhchap_ctrl_key", footer: "Optional. The server proves itself to the computer with this key.")
            Section {
                Picker("Hash", selection: $draft.text("dhchap_hash")) { ForEach(["SHA-256", "SHA-384", "SHA-512"], id: \.self) { Text($0).tag($0) } }
                Picker("Key exchange", selection: $draft.text("dhchap_dhgroup", emptyAsNull: true)) {
                    Text("None").tag("")
                    ForEach([2048, 3072, 4096, 6144, 8192], id: \.self) { Text("\(String($0))-bit").tag("\($0)-BIT") }
                }
            }
        }
    }

    private func key(_ title: String, _ name: String, footer: String) -> some View {
        Section {
            ValidatedField(key: name, errors: errors) {
                TextField("DHHC-1:\u{2026}", text: $draft.text(name, emptyAsNull: true), axis: .vertical)
                    .font(.caption.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never).privacySensitive()
            }
            HStack {
                Button("Generate") { generate(name) }
                Spacer()
                Button("Copy") { UIPasteboard.general.string = draft.text(name) }.disabled(draft[name].string == nil)
            }
            .buttonStyle(.borderless)
        } header: { Text(title) } footer: { Text(problem ?? footer) }
    }

    private func generate(_ name: String) {
        Task {
            do {
                let nqn = draft.text("hostnqn")
                let params = try JSONSerialization.data(withJSONObject: [draft.text("dhchap_hash"), nqn.isEmpty ? NSNull() : nqn] as [Any])
                draft[name] = .string(try await TrueNASNetworkManager.shared.call(method: "nvmet.host.generate_key", params: params, as: String.self))
                problem = nil
            } catch { problem = error.localizedDescription }
        }
    }
}

// MARK: - Subsystem page

struct NVMeSubsystemDetailView: View {
    let id: Int64
    @Environment(SharesViewModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: Sheet?
    @State private var pending: PendingAction?

    private enum Sheet: Identifiable {
        case edit, namespace(Draft?)
        var id: Int64 { if case .namespace(let namespace) = self { namespace?["id"].int ?? -1 } else { -2 } }
    }

    private var subsystem: Draft? { vm.nvmeSubsystems.first { $0["id"].int == id } }

    var body: some View {
        List {
            if let subsystem {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("NQN")
                        Text(subsystem.text("subnqn")).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    LabeledContent("Serial", value: subsystem.text("serial"))
                }
                namespaces
                links("Ports", empty: "Cannot be reached yet", of: vm.nvmePortLinks, to: vm.nvmePorts, type: .nvmePort, key: "port", service: "nvmet.port_subsys")
                if subsystem.bool("allow_any_host") {
                    Section("Hosts") { Text("Any host may connect") }
                } else {
                    links("Hosts", empty: "No host may connect yet", of: vm.nvmeHostLinks, to: vm.nvmeHosts, type: .nvmeHost, key: "host", service: "nvmet.host_subsys")
                }
                Section {
                    Button("Edit", systemImage: "pencil") { sheet = .edit }.requires("nvmet.subsys.update")
                    DestructiveRow("Delete", systemImage: "trash") { confirmDeletion(of: subsystem) }.requires("nvmet.subsys.delete")
                }
            }
        }
        .listStyle(.insetGrouped)
        .tightTop()
        .navigationTitle(subsystem?.text("name") ?? "Subsystem")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .accessNotice("nvmet.subsys.update")
        .confirmation($pending)
        .sheet(item: $sheet) { sheet in
            let refresh: () async -> Void = { await vm.refresh(force: true) }
            switch sheet {
            case .edit: ObjectForm(type: .nvmeSubsystem, object: subsystem, saved: refresh) { NVMeSubsystemFields(draft: $0, errors: $1) }
            case .namespace(let namespace):
                ObjectForm(type: .nvmeNamespace(in: id), object: namespace, saved: refresh) { NVMeNamespaceFields(draft: $0, errors: $1) }
            }
        }
        .errorAlert(Bindable(vm).errorMessage)
        .onChange(of: subsystem == nil) { _, isGone in if isGone { dismiss() } }
    }

    private var mine: [Draft] {
        vm.nvmeNamespaces.filter { $0["subsys"].object?["id"]?.int == id }.sorted { ($0["nsid"].int ?? 0) < ($1["nsid"].int ?? 0) }
    }

    private var namespaces: some View {
        Section {
            ForEach(mine, id: \.["id"].int) { namespace in
                Button { sheet = .namespace(namespace) } label: {
                    LabeledContent {
                        Text(namespace.bool("locked") ? "Locked" : namespace.bool("enabled") ? "Enabled" : "Disabled").foregroundStyle(Color.secondary)
                    } label: {
                        Text(namespace.text("device_path").replacingOccurrences(of: "zvol/", with: "")).foregroundStyle(Color.primary)
                        Text("Namespace \(namespace.text("nsid"))").foregroundStyle(Color.secondary)
                    }
                }
                .requires("nvmet.namespace.update")
                .swipeActions {
                    Button("Remove", systemImage: "minus.circle", role: .destructive) {
                        remove("nvmet.namespace.delete", namespace, title: "Remove Namespace", target: namespace.text("device_path"),
                               effect: "Computers that use it lose this disk. The \(namespace.text("device_type") == "FILE" ? "file" : "zvol") and its data stay.")
                    }
                    .requires("nvmet.namespace.delete")
                }
            }
            Button("Add Namespace", systemImage: "plus") { sheet = .namespace(nil) }.requires("nvmet.namespace.create")
        } header: { Text("Namespaces") } footer: { Text(mine.isEmpty ? "Hosts see no disks until you add a namespace." : "Tap to edit, swipe to remove.") }
    }

    /// The ports or hosts joined to this subsystem.
    private func links(_ title: String, empty: String, of links: [Draft], to all: [Draft], type: ObjectType, key: String, service: String) -> some View {
        let mine = links.filter { $0["subsys"].object?["id"]?.int == id }
        let used = Set(mine.compactMap { $0[key].object?["id"]?.int })
        let free = all.filter { !used.contains($0["id"].int ?? -1) }
        return Section {
            if mine.isEmpty { Text(empty).foregroundStyle(.orange) }
            ForEach(mine, id: \.["id"].int) { link in
                let name = type.title(Draft(link[key].object ?? [:]))
                Text(name).font(key == "host" ? .callout.monospaced() : .body)
                    .swipeActions {
                        Button("Remove", systemImage: "minus.circle", role: .destructive) {
                            remove("\(service).delete", link, title: "Remove \(type.name)", target: name, effect: "Connections that rely on it are lost.")
                        }
                        .requires("\(service).delete")
                    }
            }
            if !free.isEmpty {
                RowMenu("Add \(type.name)", systemImage: "plus") {
                    ForEach(free, id: \.["id"].int) { other in
                        Button(type.title(other)) { join(service, ["\(key)_id": other["id"], "subsys_id": .int(id)]) }
                    }
                }
                .requires("\(service).create")
            }
        } header: { Text(title) } footer: {
            if all.isEmpty { Text("Create a \(type.name.lowercased()) first, from Manage NVMe-oF on the Shares page.") }
        }
    }

    private func join(_ service: String, _ link: [String: JSONValue]) {
        Task {
            do { try await vm.save(service, id: nil, Draft(link)) } catch { vm.errorMessage = error.localizedDescription }
        }
    }

    private func remove(_ method: String, _ object: Draft, title: String, target: String, effect: String) {
        guard let id = object["id"].int else { return }
        pending = PendingAction(title: title, target: target, effects: [effect], button: "Remove") {
            Task { await vm.delete(method, id: Int(id), done: "Removed") }
        }
    }

    private func confirmDeletion(of subsystem: Draft) {
        let name = subsystem.text("name")
        var effects = ["Computers connected to it lose its disks."]
        if !mine.isEmpty { effects.append("\(mine.count) namespace\(mine.count == 1 ? " is" : "s are") removed. The zvols, files and their data stay.") }
        pending = PendingAction(title: "Delete Subsystem", target: name, effects: effects, button: "Delete Subsystem") {
            Task {
                // Without force the server refuses while anything is joined to it.
                do {
                    try await TrueNASNetworkManager.shared.removeForced("nvmet.subsys.delete", id: Int(id))
                    Notices.shared.show("\(name) deleted")
                } catch { vm.errorMessage = error.localizedDescription }
                await vm.refresh(force: true)
            }
        }
    }
}

// MARK: - Service

struct NVMeServiceForm: View {
    var body: some View {
        ConfigForm(title: "NVMe-oF Settings", service: "nvmet.global", shownFields: ["basenqn", "rdma", "ana"]) { $draft, errors in
            Section {
                TextSetting(title: "Base NQN", key: "basenqn", draft: $draft, errors: errors)
            } footer: { Text("Used to name new subsystems.") }
            Section {
                ValidatedField(key: "rdma", errors: errors) { Toggle("RDMA", isOn: $draft.bool("rdma")) }
                Toggle("Tell hosts about other ports", isOn: $draft.bool("xport_referral"))
            } footer: { Text("RDMA needs a suitable network card.") }
        }
    }
}

struct NVMeSessionsView: View {
    let subsystems: [Draft]
    @State private var sessions: [Draft] = []
    @State private var failures = LoadFailures()

    var body: some View {
        ListState(isEmpty: sessions.isEmpty, failures: failures, sections: ["sessions"],
                  empty: EmptyText("Nothing Is Connected", icon: "desktopcomputer", detail: "Computers using a subsystem appear here."), refresh: load) {
            List(Array(sessions.enumerated()), id: \.offset) { _, session in
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.text("host_traddr")).font(.body.weight(.medium))
                    Text(session.text("hostnqn")).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Text(subsystems.first { $0["id"] == session["subsys_id"] }?.text("name") ?? "").font(.caption).foregroundStyle(.tint)
                }
            }
        }
        .tightTop()
        .navigationTitle("NVMe-oF Sessions")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .task { await load() }
    }

    private func load() async {
        if let value = failures.value("sessions", await attempt { try await TrueNASNetworkManager.shared.call(method: "nvmet.global.sessions", as: [Draft].self) }) { sessions = value }
    }
}
