import SwiftUI

/// A container on 27.0 or later. Older servers keep theirs elsewhere, and the app only lists those.
struct ContainerDetailView: View {
    let container: Container
    let id: Int
    let servicesVM: ServicesViewModel
    @State private var details: Draft?
    @State private var problem: String?
    @State private var pending: PendingAction?
    @State private var sheet: Sheet?
    @State private var isBusy = false
    @State private var deviceForms = DeviceForms()
    @State private var use: ContainerUse?
    @Environment(\.dismiss) private var dismiss

    private enum Sheet: Int, Identifiable { case edit, delete; var id: Int { rawValue } }
    private var name: String { details?["name"].string ?? container.name }
    private var state: VMState { VMState(rawValue: details?["status"].object?["state"]?.string ?? "") ?? container.status }

    var body: some View {
        List {
            MachineHeader(name: name, state: state, note: details?.text("description") ?? container.description)
            Section("Controls") {
                if isBusy { ProgressView().frame(maxWidth: .infinity) }
                else if state == .stopped {
                    Button("Start", systemImage: "play.fill") { run("container.start", [id], isJob: false, done: "Started") }.requires("container.start")
                } else {
                    if state == .running { NavigationLink { ShellView(target: .container(id: id, name: name)) } label: { Label("Shell", systemImage: "apple.terminal") } }
                    Button("Restart", systemImage: "arrow.clockwise") {
                        confirm("Restart", ["It is asked to shut down, and stopped if it has not after its time limit.", "Then it starts again."]) { restart() }
                    }
                    .requires("container.stop")
                    DestructiveRow("Shut Down", systemImage: "stop.fill") {
                        confirm("Shut Down", ["Everything in it is asked to stop."]) { run("container.stop", [id, [String: Any]()], isJob: true, done: "Shut down") }
                    }
                    .requires("container.stop")
                    DestructiveRow("Force Stop", systemImage: "power") {
                        confirm("Force Stop", ["Everything in it stops at once.", "Unsaved work is lost."]) { run("container.stop", [id, ["force": true]], isJob: true, done: "Stopped") }
                    }
                    .requires("container.stop")
                }
            }
            if state == .running {
                Section("Use") {
                    LabeledContent("CPU", value: use?.cpu.map { "\(Int($0.rounded()))%" } ?? "\u{2013}")
                    LabeledContent("Memory", value: use?.memory.map { Int64($0).formatted(.byteCount(style: .memory)) } ?? "\u{2013}")
                }
                .monospacedDigit()
                .task(id: ServerEvents.shared.connections) {
                    await ServerEvents.shared.follow("container.metrics", #"{"interval": 3}"#) { use = ContainerUse(event: $0, container: id) ?? use }
                }
            }
            DeviceSection(owner: .container, devices: (details?["devices"].array ?? []).compactMap { $0.object.map(Draft.init) }, isStopped: state == .stopped, forms: deviceForms)
            Section("Configuration") {
                LabeledContent("Memory limit", value: container.formattedMemory)
                LabeledContent("Starts with the server", value: container.autostart ? "Yes" : "No")
                if let details {
                    LabeledContent("Dataset", value: details.text("dataset"))
                    LabeledContent("Users inside", value: details["idmap"].object == nil ? "Same as the server\u{2019}s" : "Kept apart")
                }
            }
        }
        .tightTop()
        .navigationTitle(name)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Container Actions", systemImage: "ellipsis") {
                    Button("Settings", systemImage: "gearshape") { sheet = .edit }.requires("container.update")
                    Button("Delete", systemImage: "trash", role: .destructive) { sheet = .delete }.requires("container.delete")
                }
                .disabled(details == nil)
            }
        }
        .deviceForms(deviceForms, owner: .container, id: Int64(id)) { await load() }
        .confirmation($pending)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .edit: ContainerSettingsForm(container: details ?? Draft(), isStopped: state == .stopped, done: load)
            case .delete:
                ContainerDeleteForm(id: id, name: name, isActive: state != .stopped) {
                    await servicesVM.refresh(force: true)
                    if !servicesVM.containers.contains(where: { $0.id == container.id }) { dismiss() }
                }
            }
        }
        .errorAlert($problem)
        .task { await load() }
        .reload(on: "container.query") { await load() }
    }

    private func confirm(_ title: String, _ effects: [String], _ action: @escaping () -> Void) {
        pending = PendingAction(title: title, target: name, effects: effects, button: title, perform: action)
    }

    private func perform(_ done: String, _ work: @escaping () async throws -> Void) {
        Haptics.impact()
        Task {
            isBusy = true
            defer { isBusy = false }
            do { try await work(); Notices.shared.show("\(done): \(name)") } catch { problem = error.localizedDescription }
            await load()
        }
    }

    private func run(_ method: String, _ params: [Any], isJob: Bool, done: String) {
        guard let body = try? JSONSerialization.data(withJSONObject: params) else { return }
        perform(done) {
            if isJob { try await TrueNASNetworkManager.shared.runJob(method, body, title: "\(done): \(name)") }
            else { try await TrueNASNetworkManager.shared.call(method: method, params: body) }
        }
    }

    private func restart() {
        perform("Restarted") {
            try await TrueNASNetworkManager.shared.runJob("container.stop", JSONSerialization.data(withJSONObject: [id, ["force_after_timeout": true]] as [Any]), title: "Stop \(name)")
            try await TrueNASNetworkManager.shared.send("container.start", [id])
        }
    }

    private func load() async {
        await servicesVM.refresh(force: true)
        do {
            let params = try JSONSerialization.data(withJSONObject: [[["id", "=", id]]])
            if let found = try await TrueNASNetworkManager.shared.call(method: "container.query", params: params, as: [Draft].self).first(where: { $0["id"].int == Int64(id) }) { details = found }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
}

/// Taken from the server's cgroup figures: `{"1": {"cpu": {"cpu_user_percentage": 2}, "mem_usage": {"mem_usage_ram_mib": 90}}}`.
nonisolated struct ContainerUse {
    var cpu: Double?
    var memory: Double?

    init?(event: Data, container: Int) {
        nonisolated struct Event: Decodable { let fields: [String: [String: [String: Double?]]] }
        guard let groups = try? JSONDecoder().decode(Event.self, from: event).fields[String(container)] else { return nil }
        if let values = groups["cpu"]?.values.compactMap({ $0 }), !values.isEmpty { cpu = values.reduce(0, +) }
        if let ram = groups["mem_usage"]?.first(where: { $0.key.contains("_ram_") }), let value = ram.value {
            memory = value * (ram.key.hasSuffix("mib") ? 1_048_576 : ram.key.hasSuffix("kib") ? 1024 : 1)
        }
    }
}

private struct ContainerFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    var canRename = true
    static let shown: Set<String> = ["name", "description", "memory", "cpuset", "shutdown_timeout", "init", "initdir", "inituser", "initgroup"]

    var body: some View {
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required").disabled(!canRename)
            TextSetting(title: "Description", key: "description", draft: $draft, errors: errors)
            Toggle("Start with the server", isOn: $draft.bool("autostart"))
        } footer: { Text(canRename ? "Letters, digits, dashes and dots." : "Stop it to change its name.") }
        Section("Limits") {
            NumberSetting(title: "Memory (MiB)", key: "memory", draft: $draft, errors: errors, prompt: "No limit")
            TextSetting(title: "Use only CPUs", key: "cpuset", draft: $draft, errors: errors, prompt: "All", emptyAsNull: true)
            NumberSetting(title: "Shutdown limit (s)", key: "shutdown_timeout", draft: $draft, errors: errors, prompt: "90")
        }
        Section {
            Picker("Clock", selection: $draft.text("time")) { Text("Local time").tag("LOCAL"); Text("UTC").tag("UTC") }
            Picker("Privileges", selection: $draft.text("capabilities_policy")) { Text("Standard").tag("DEFAULT"); Text("All").tag("ALLOW"); Text("None").tag("DENY") }
            TextSetting(title: "First program", key: "init", draft: $draft, errors: errors, prompt: "/sbin/init")
            TextSetting(title: "Its folder", key: "initdir", draft: $draft, errors: errors, emptyAsNull: true)
            TextSetting(title: "Its user", key: "inituser", draft: $draft, errors: errors, emptyAsNull: true)
            TextSetting(title: "Its group", key: "initgroup", draft: $draft, errors: errors, emptyAsNull: true)
        } header: { Text("Advanced") } footer: {
            if draft.text("capabilities_policy") == "ALLOW" { Text("Software in it may be able to take over the server.").foregroundStyle(.orange) }
        }
    }

    static func isValid(_ draft: Draft) -> Bool {
        draft.text("name").range(of: "^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$", options: .regularExpression) != nil && !draft.text("init").isEmpty
            && (draft["memory"].int.map { $0 >= 20 } ?? true)
    }
}

private struct ContainerSettingsForm: View {
    let container: Draft
    let isStopped: Bool
    let done: () async -> Void
    @State private var draft: Draft

    init(container: Draft, isStopped: Bool, done: @escaping () async -> Void) {
        self.container = container
        self.isStopped = isStopped
        self.done = done
        _draft = State(initialValue: container)
    }

    var body: some View {
        ServerForm(title: "Container Settings", submitLabel: "Save", shownFields: ContainerFields.shown, canSubmit: draft != container && ContainerFields.isValid(draft), isLong: true) {
            try await TrueNASNetworkManager.shared.update("container.update", id: Int(container["id"].int ?? 0), draft.changes(from: container))
            Notices.shared.show(isStopped ? "Changes saved" : "Saved. It applies after a restart.")
            await done()
        } fields: { ContainerFields(draft: $draft, errors: $0, canRename: isStopped) }
    }
}

private struct ContainerDeleteForm: View {
    let id: Int
    let name: String
    let isActive: Bool
    let done: () async -> Void
    @State private var isForced = false
    @State private var isRecursive = false
    @State private var typed = ""

    var body: some View {
        ServerForm(title: "Delete \(name)", submitLabel: "Delete", shownFields: [], canSubmit: typed == name && (!isActive || isForced), isLong: true) {
            try await JobCenter.shared.launch("container.delete", JSONSerialization.data(withJSONObject: [id, ["force": isForced, "recursive": isRecursive]] as [Any]), title: "Delete \(name)", then: done)
        } fields: { _ in
            Section {
                if isActive { Toggle("Stop it first", isOn: $isForced) }
                TextField("Type \(name) to confirm", text: $typed).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("confirmName")
            } footer: { Text("Everything stored in the container is destroyed. Folders of yours that it used are not touched. This cannot be undone.").foregroundStyle(.red) }
            Section {
                Toggle("Snapshots too", isOn: $isRecursive)
            } footer: { Text("Needed if its dataset has snapshots or datasets inside it. Clones made from those snapshots are destroyed as well.") }
        }
    }
}

// MARK: - New container

nonisolated struct ContainerImage: Decodable, Identifiable, Sendable {
    nonisolated struct Version: Decodable, Sendable { let version: String }
    /// Such as "ubuntu:noble:amd64:default".
    let name: String
    let versions: [Version]
    var id: String { name }
    var latest: String? { versions.map(\.version).max() }
    private var parts: [String] { name.split(separator: ":").map(String.init) }
    var architecture: String? { parts.count > 2 ? parts[2] : nil }
    var title: String {
        guard parts.count > 1 else { return name }
        let variant = parts.count > 3 && parts[3] != "default" ? " (\(parts[3]))" : ""
        return "\(parts[0].capitalized) \(parts[1])\(variant)"
    }
}

struct ContainerForm: View {
    let done: () async -> Void
    private enum Users: String, CaseIterable { case shared = "Kept apart", isolated = "Kept apart, own range", server = "Same as the server\u{2019}s" }
    @State private var draft = Draft([
        "name": .string(""), "description": .string(""), "autostart": .bool(true), "memory": .null, "cpuset": .null, "shutdown_timeout": .int(90), "time": .string("LOCAL"),
        "capabilities_policy": .string("DEFAULT"), "init": .string("/sbin/init"), "initdir": .null, "inituser": .null, "initgroup": .null, "pool": .null])
    @State private var image: ContainerImage?
    @State private var users = Users.shared
    @State private var pools: [String] = []
    @State private var preferred: String?

    var body: some View {
        ServerForm(title: "New Container", submitLabel: "Create", shownFields: ContainerFields.shown,
                   canSubmit: ContainerFields.isValid(draft) && image?.latest != nil && (preferred != nil || draft["pool"].string != nil), isLong: true) {
            guard let image, let version = image.latest else { return }
            var new = draft
            new["image"] = .object(["name": .string(image.name), "version": .string(version)])
            new["idmap"] = users == .server ? .null : .object(users == .shared ? ["type": .string("DEFAULT")] : ["type": .string("ISOLATED"), "slice": .null])
            // Downloading an image can take minutes, so the form does not wait for it.
            try await JobCenter.shared.launch("container.create", JSONSerialization.data(withJSONObject: [new.any]), title: "Create \(draft.text("name"))", then: done)
        } fields: { errors in
            Section {
                NavigationLink { ContainerImagePicker(image: $image) } label: { LabeledContent("Image", value: image?.title ?? "Choose") }
                Picker("Pool", selection: $draft.text("pool", emptyAsNull: true)) {
                    Text(preferred.map { "Preferred (\($0))" } ?? "Choose").tag("")
                    ForEach(pools, id: \.self) { Text($0).tag($0) }
                }
            }
            ContainerFields(draft: $draft, errors: errors)
            Section {
                Picker("Users inside", selection: $users) { ForEach(Users.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            } footer: {
                if users == .server { Text("Root in the container is root on the server. Only for software you trust fully.").foregroundStyle(.orange) }
                else { Text("Root in the container has no rights on the server. This cannot be changed later.") }
            }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            pools = ((await optional("the pools") { try await network.fetchDraft("container.pool_choices") })?.values.keys.sorted()) ?? []
            preferred = (await optional("the preferred pool") { try await network.fetchDraft("lxc.config") })?["preferred_pool"].string
        }
    }
}

private struct ContainerImagePicker: View {
    @Binding var image: ContainerImage?
    @State private var images: [ContainerImage] = []
    @State private var failures = LoadFailures()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ItemList(items: images, failures: failures, section: "images", empty: EmptyText("No Images", icon: "shippingbox", detail: "The image registry lists none."),
                 searchText: { [$0.title, $0.name] }, sorts: [.text("Name") { $0.title }], refresh: load) { item in
            Button { image = item; dismiss() } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).foregroundStyle(Color.primary)
                        Text(item.name).font(.caption).foregroundStyle(Color.secondary)
                    }
                    Spacer()
                    if item.id == image?.id { Image(systemName: "checkmark").accessibilityLabel("Chosen") }
                }
                .contentShape(Rectangle())
            }
        }
        .navigationTitle("Image")
        .toolbarTitleDisplayMode(.inline)
        .task { if images.isEmpty { await load() } }
    }

    private func load() async {
        guard let all = failures.value("images", await attempt { try await TrueNASNetworkManager.shared.call(method: "container.image.query_registry", as: [ContainerImage].self) }) else { return }
        // TrueNAS runs on 64-bit Intel and AMD processors only.
        images = all.filter { $0.architecture == nil || $0.architecture == "amd64" }
    }
}

struct ContainerDefaultsForm: View {
    @State private var pools: [String] = []
    @State private var bridges: [(value: String, title: String)] = []

    var body: some View {
        ConfigForm(title: "Container Settings", service: "lxc", shownFields: ["preferred_pool", "v4_network", "v6_network"]) { $draft, errors in
            Section {
                Picker("Preferred pool", selection: $draft.text("preferred_pool", emptyAsNull: true)) {
                    Text("None").tag("")
                    ForEach(pools, id: \.self) { Text($0).tag($0) }
                }
            } footer: { Text("Where new containers are kept.") }
            Section {
                Picker("Network", selection: $draft.text("bridge", emptyAsNull: true)) {
                    Text("Automatic").tag("")
                    ForEach(bridges, id: \.value) { Text($0.title).tag($0.value) }
                }
                if draft["bridge"].string == nil {
                    TextSetting(title: "IPv4 network", key: "v4_network", draft: $draft, errors: errors)
                    TextSetting(title: "IPv6 network", key: "v6_network", draft: $draft, errors: errors)
                }
            } footer: { Text("Automatic gives containers a private network behind the server. Choose a bridge to put them on yours.") }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            pools = ((await optional("the pools") { try await network.fetchDraft("container.pool_choices") })?.values.keys.sorted()) ?? []
            bridges = ((await optional("the bridges") { try await network.fetchDraft("lxc.bridge_choices") })?.values ?? [:]).filter { $0.value.string != "Automatic" && !$0.key.isEmpty }
                .map { ($0.key, $0.value.string ?? $0.key) }.sorted { $0.0 < $1.0 }
        }
    }
}
