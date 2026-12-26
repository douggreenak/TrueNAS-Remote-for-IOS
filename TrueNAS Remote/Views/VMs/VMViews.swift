import SwiftUI

struct VMDetailView: View {
    let virtualMachine: VirtualMachine
    let servicesVM: ServicesViewModel
    @State private var machine: Draft?
    @State private var problem: String?
    @State private var pending: PendingAction?
    @State private var sheet: Sheet?
    @State private var log: ServerLog?
    @State private var deviceForms = DeviceForms()
    @State private var isBusy = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private enum Sheet: Int, Identifiable { case edit, clone, delete; var id: Int { rawValue } }

    private var id: Int { virtualMachine.id }
    private var name: String { machine?["name"].string ?? virtualMachine.name }
    private var state: VMState { VMState(rawValue: machine?["status"].object?["state"]?.string ?? "") ?? virtualMachine.status }
    private var devices: [Draft] { (machine?["devices"].array ?? []).compactMap { $0.object.map(Draft.init) } }

    var body: some View {
        List {
            MachineHeader(name: name, state: state, note: machine?.text("description") ?? virtualMachine.description)
            controls
            Section("Resources") {
                LabeledContent("Virtual CPUs", value: "\(virtualMachine.cpuCount)")
                LabeledContent("Memory", value: virtualMachine.formattedMemory)
            }
            DeviceSection(owner: .vm, devices: devices, isStopped: state == .stopped, forms: deviceForms)
            Section("Configuration") {
                LabeledContent("Firmware", value: virtualMachine.bootloader == "UEFI_CSM" ? "Legacy BIOS" : virtualMachine.bootloader)
                LabeledContent("Starts with the server", value: virtualMachine.autostart ? "Yes" : "No")
                if let pid = virtualMachine.pid { LabeledContent("Process ID", value: String(pid)) }
            }
        }
        .tightTop()
        .navigationTitle(name)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("VM Actions", systemImage: "ellipsis") {
                    Button("Settings", systemImage: "gearshape") { sheet = .edit }.requires("vm.update")
                    Button("Clone", systemImage: "plus.square.on.square") { sheet = .clone }.requires("vm.clone")
                    Button("Log", systemImage: "text.alignleft") { fetchLog() }
                    Button("Delete", systemImage: "trash", role: .destructive) { sheet = .delete }.requires("vm.delete")
                }
                .disabled(machine == nil)
            }
        }
        .deviceForms(deviceForms, owner: .vm, id: Int64(id)) { await load() }
        .confirmation($pending)
        .sheet(item: $sheet) { sheet in
            let machine = machine ?? Draft()
            switch sheet {
            case .edit:   VMSettingsForm(machine: machine, isActive: state != .stopped, done: load)
            case .clone:  VMCloneForm(id: id, name: name, done: load)
            case .delete: VMDeleteForm(id: id, name: name, isActive: state != .stopped, disks: devices.filter { DeviceKind.of($0) == .disk }.map { DeviceKind.disk.detail(Draft($0["attributes"].object ?? [:])) }) {
                await servicesVM.refresh(force: true)
                if !servicesVM.vms.contains(where: { $0.id == id }) { dismiss() }
            }
            }
        }
        .background { Color.clear.sheet(item: $log) { ServerLogView(log: $0) } }
        .errorAlert($problem)
        .task { await load() }
        .reload(on: "vm.query") { await load() }
    }

    private var controls: some View {
        Section {
            if isBusy || servicesVM.actingVMIDs.contains(id) { ProgressView().frame(maxWidth: .infinity) }
            else {
                switch state {
                case .running:
                    if devices.contains(where: { DeviceKind.of($0) == .display && $0["attributes"].object?["web"]?.bool == true }) {
                        Button("Open Display", systemImage: "display") { openDisplay() }
                    }
                    NavigationLink { ShellView(target: .virtualMachine(id: id, name: name)) } label: { Label("Serial Console", systemImage: "apple.terminal") }
                    Button("Pause", systemImage: "pause.fill") { run("vm.suspend", [id], done: "Paused") }.requires("vm.suspend")
                    Button("Restart", systemImage: "arrow.clockwise") {
                        confirm("Restart", ["It is asked to shut down, and switched off if it has not after its time limit.", "Then it starts again."]) { run("vm.restart", [id], isJob: true, done: "Restarted") }
                    }
                    .requires("vm.restart")
                    DestructiveRow("Shut Down", systemImage: "stop.fill") {
                        confirm("Shut Down", ["Its system is asked to shut down. It may ignore that."]) { run("vm.stop", [id, [String: Any]()], isJob: true, done: "Shut down") }
                    }
                    .requires("vm.stop")
                    powerOff
                case .suspended:
                    Button("Resume", systemImage: "play.fill") { run("vm.resume", [id], done: "Resumed") }.requires("vm.resume")
                    powerOff
                default:
                    Button("Start", systemImage: "play.fill") { run("vm.start", [id], done: "Started") }.requires("vm.start")
                    Button("Start Even If Memory Is Short", systemImage: "memorychip") {
                        confirm("Start", ["The server may run out of memory, which can stop apps and other virtual machines."]) { run("vm.start", [id, ["overcommit": true]], done: "Started") }
                    }
                    .requires("vm.start")
                }
            }
        } header: { Text("Controls") }
    }

    private var powerOff: some View {
        DestructiveRow("Force Power Off", systemImage: "power") {
            confirm("Force Power Off", ["It stops at once, as if its plug were pulled.", "Unsaved work is lost, and its disks may be damaged."]) { run("vm.poweroff", [id], done: "Powered off") }
        }
        .requires("vm.poweroff")
    }

    private func confirm(_ title: String, _ effects: [String], _ action: @escaping () -> Void) {
        pending = PendingAction(title: title, target: name, effects: effects, button: title, perform: action)
    }

    private func run(_ method: String, _ params: [Any], isJob: Bool = false, done: String) {
        guard let body = try? JSONSerialization.data(withJSONObject: params) else { return }
        Haptics.impact()
        Task {
            isBusy = true
            defer { isBusy = false }
            do {
                if isJob { try await TrueNASNetworkManager.shared.runJob(method, body, title: "\(done): \(name)") }
                else { try await TrueNASNetworkManager.shared.call(method: method, params: body) }
                Notices.shared.show("\(done): \(name)")
            } catch { problem = error.localizedDescription }
            await load()
        }
    }

    private func load() async {
        await servicesVM.refresh(force: true)
        do {
            let params = try JSONSerialization.data(withJSONObject: [[["id", "=", id]]])
            // Empty once it is deleted, which the delete form handles.
            if let found = try await TrueNASNetworkManager.shared.call(method: "vm.query", params: params, as: [Draft].self).first(where: { $0["id"].int == Int64(id) }) { machine = found }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private func openDisplay() {
        nonisolated struct Answer: Decodable, Sendable { let error: String?; let uri: String? }
        Task {
            do {
                let network = TrueNASNetworkManager.shared
                let params: [Any] = [id, await network.serverAddress, ["protocol": "HTTPS"]]
                let answer = try await network.call(method: "vm.get_display_web_uri", params: JSONSerialization.data(withJSONObject: params), as: Answer.self)
                if let url = answer.uri.flatMap(URL.init) { openURL(url) } else { problem = answer.error ?? "The server gave no address for the display." }
            } catch { problem = error.localizedDescription }
        }
    }

    private func fetchLog() {
        Task {
            do {
                let data = try await TrueNASNetworkManager.shared.download("vm.log_file_download", [id], filename: "\(name).log")
                log = ServerLog(title: "\(name) Log", text: String(decoding: data, as: UTF8.self))
            } catch { problem = error.localizedDescription }
        }
    }
}

/// The name and state at the top of a virtual machine's or container's page.
struct MachineHeader: View {
    let name: String
    let state: VMState
    let note: String

    var body: some View {
        Section {
            HStack(spacing: 16) {
                Image(systemName: state.icon).font(.system(size: 28)).foregroundStyle(state.color)
                    .frame(width: 60, height: 60).background(state.color.opacity(0.15), in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(name).font(.title2.bold())
                    Text(state.label).font(.subheadline).foregroundStyle(state.color)
                }
            }
            .padding(.vertical, 4)
            if !note.isEmpty { Text(note).foregroundStyle(.secondary) }
        }
    }
}

struct ServerLog: Identifiable { let id = UUID(); let title: String; let text: String }

struct ServerLogView: View {
    let log: ServerLog
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // One view per line keeps long logs quick.
        let lines = log.text.split(separator: "\n", omittingEmptySubsequences: false).suffix(5000).map(String.init)
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).font(.caption2.monospaced()).textSelection(.enabled) }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .overlay { if log.text.isEmpty { ContentUnavailableView("Empty Log", systemImage: "text.alignleft") } }
            .navigationTitle(log.title)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { ShareLink(item: log.text) }
            }
        }
    }
}

// MARK: - Settings

private struct VMFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    let isNew: Bool
    var isActive = false

    var body: some View {
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required").disabled(isActive)
            TextSetting(title: "Description", key: "description", draft: $draft, errors: errors)
            Toggle("Start with the server", isOn: $draft.bool("autostart"))
        } footer: { Text(isActive ? "Stop it to change its name." : "Letters, digits and underscores only.") }
        Section {
            NumberSetting(title: "CPU sockets", key: "vcpus", draft: $draft, errors: errors, prompt: "1")
            NumberSetting(title: "Cores per socket", key: "cores", draft: $draft, errors: errors, prompt: "1")
            NumberSetting(title: "Threads per core", key: "threads", draft: $draft, errors: errors, prompt: "1")
            Picker("CPU model", selection: $draft.text("cpu_mode")) {
                Text("Same as the server").tag("HOST-PASSTHROUGH"); Text("Close to the server").tag("HOST-MODEL"); Text("Generic").tag("CUSTOM")
            }
            NumberSetting(title: "Memory (MiB)", key: "memory", draft: $draft, errors: errors, prompt: "Required")
            NumberSetting(title: "Least memory (MiB)", key: "min_memory", draft: $draft, errors: errors, prompt: "Same")
        } header: { Text("CPU and Memory") } footer: {
            Text("\(Self.cpus(draft)) virtual CPUs in all. With a least amount of memory, the server can take back what is not in use.")
        }
        Section("System") {
            Picker("Firmware", selection: $draft.text("bootloader")) { Text("UEFI").tag("UEFI"); Text("Legacy BIOS").tag("UEFI_CSM") }
            if isNew { Toggle("Secure Boot", isOn: $draft.bool("enable_secure_boot")) }
            Toggle("Trusted Platform Module", isOn: $draft.bool("trusted_platform_module"))
            Toggle("Hyper-V features for Windows", isOn: $draft.bool("hyperv_enlightenments"))
            Picker("Clock", selection: $draft.text("time")) { Text("Local time").tag("LOCAL"); Text("UTC").tag("UTC") }
            NumberSetting(title: "Shutdown limit (s)", key: "shutdown_timeout", draft: $draft, errors: errors, prompt: "90")
        }
        Section("Advanced") {
            TextSetting(title: "Use only CPUs", key: "cpuset", draft: $draft, errors: errors, prompt: "All", emptyAsNull: true)
            Toggle("Pin virtual CPUs", isOn: $draft.bool("pin_vcpus")).disabled(draft.text("cpuset").isEmpty)
            TextSetting(title: "Use only NUMA nodes", key: "nodeset", draft: $draft, errors: errors, prompt: "All", emptyAsNull: true)
            Toggle("Pause during snapshots", isOn: $draft.bool("suspend_on_snapshot"))
            Toggle("Hide that it is virtual", isOn: $draft.bool("hide_from_msr"))
            Toggle("Always have a display", isOn: $draft.bool("ensure_display_device"))
            TextSetting(title: "Extra arguments", key: "command_line_args", draft: $draft, errors: errors)
        }
    }

    static let shown: Set<String> = ["name", "description", "vcpus", "cores", "threads", "memory", "min_memory", "shutdown_timeout", "cpuset", "nodeset", "command_line_args"]
    static func cpus(_ draft: Draft) -> Int64 { ["vcpus", "cores", "threads"].reduce(1) { $0 * max(1, min(draft[$1].int ?? 1, 1024)) } }
    static func isValid(_ draft: Draft) -> Bool {
        draft.text("name").range(of: "^[A-Za-z0-9_]+$", options: .regularExpression) != nil && (draft["memory"].int ?? 0) >= 20
            && ["vcpus", "cores", "threads"].allSatisfy { (draft[$0].int ?? 0) >= 1 }
    }
}

private struct VMSettingsForm: View {
    let machine: Draft
    let isActive: Bool
    let done: () async -> Void
    @State private var draft: Draft

    init(machine: Draft, isActive: Bool, done: @escaping () async -> Void) {
        self.machine = machine
        self.isActive = isActive
        self.done = done
        _draft = State(initialValue: machine)
    }

    var body: some View {
        ServerForm(title: "VM Settings", submitLabel: "Save", shownFields: VMFields.shown, canSubmit: draft != machine && VMFields.isValid(draft), isLong: true) {
            var changes = draft.changes(from: machine)
            // The server takes a CPU model only for the generic mode.
            if changes.has("cpu_mode"), draft.text("cpu_mode") != "CUSTOM" { changes["cpu_model"] = .null }
            try await TrueNASNetworkManager.shared.update("vm.update", id: Int(machine["id"].int ?? 0), changes)
            Notices.shared.show(isActive ? "Saved. It applies after a restart." : "Changes saved")
            await done()
        } fields: { VMFields(draft: $draft, errors: $0, isNew: false, isActive: isActive) }
    }
}

private struct VMCloneForm: View {
    let id: Int
    let name: String
    let done: () async -> Void
    @State private var newName = ""

    var body: some View {
        ServerForm(title: "Clone \(name)", submitLabel: "Clone", shownFields: []) {
            try await TrueNASNetworkManager.shared.send("vm.clone", newName.isEmpty ? [id] : [id, newName])
            Notices.shared.show("\(name) cloned")
            await done()
        } fields: { _ in
            Section {
                TextField("\(name)_clone0", text: $newName).autocorrectionDisabled().textInputAutocapitalization(.never)
            } header: { Text("Name") } footer: { Text("The copy\u{2019}s disks start as clones of these, so they take little space at first. The snapshots they come from must stay.") }
        }
    }
}

private struct VMDeleteForm: View {
    let id: Int
    let name: String
    let isActive: Bool
    let disks: [String]
    let done: () async -> Void
    @State private var destroys = false
    @State private var isForced = false
    @State private var typed = ""

    var body: some View {
        ServerForm(title: "Delete \(name)", submitLabel: "Delete", shownFields: [], canSubmit: typed == name && (!isActive || isForced), isLong: true) {
            try await TrueNASNetworkManager.shared.send("vm.delete", [id, ["zvols": destroys, "force": isForced]])
            Notices.shared.show("\(name) deleted")
            await done()
        } fields: { _ in
            Section {
                if isActive { Toggle("Power it off first", isOn: $isForced) }
                TextField("Type \(name) to confirm", text: $typed).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("confirmName")
            } footer: { Text(isActive ? "It is running. Unsaved work is lost." : "Its settings are deleted. This cannot be undone.") }
            if !disks.isEmpty {
                Section {
                    Toggle("Destroy its disks", isOn: $destroys)
                    ForEach(disks, id: \.self) { Text($0).font(.callout.monospaced()) }
                } footer: {
                    if destroys { Text("Everything on these zvols is destroyed, with their snapshots.").foregroundStyle(.red) } else { Text("The zvols stay on the server.") }
                }
            }
        }
    }
}

// MARK: - New virtual machine

struct VMWizard: View {
    let done: () async -> Void
    private enum Guest: String, CaseIterable { case linux = "Linux or other", windows = "Windows" }
    private enum Storage: String, CaseIterable { case new = "New", existing = "Existing", none = "None" }

    @State private var guest = Guest.linux
    @State private var draft = Self.blank
    @State private var storage = Storage.new
    @State private var disk = DeviceKind.disk.attributes
    @State private var adapter = DeviceKind.nic.attributes
    @State private var media = ""
    @State private var hasDisplay = true
    @State private var password = ""
    @State private var parents: [String] = []
    @State private var zvols: [(value: String, title: String)] = []
    @State private var networks: [String] = []
    @State private var starts = false
    /// Set once the server has made it, so that trying again adds only what is missing.
    @State private var created: Int64?
    @State private var added: Set<DeviceKind> = []

    private static let blank = Draft([
        "name": .string(""), "description": .string(""), "vcpus": .int(1), "cores": .int(2), "threads": .int(1), "memory": .int(4096), "min_memory": .null,
        "cpu_mode": .string("HOST-MODEL"), "bootloader": .string("UEFI"), "enable_secure_boot": .bool(false), "trusted_platform_module": .bool(false),
        "hyperv_enlightenments": .bool(false), "time": .string("UTC"), "shutdown_timeout": .int(90), "autostart": .bool(true), "cpuset": .null, "nodeset": .null,
        "pin_vcpus": .bool(false), "suspend_on_snapshot": .bool(false), "hide_from_msr": .bool(false), "ensure_display_device": .bool(true), "command_line_args": .string("")])

    private var isReady: Bool {
        VMFields.isValid(draft) && (storage == .none || DeviceKind.disk.isValid(disk)) && (media.isEmpty || media.hasPrefix("/mnt/")) && (!hasDisplay || !password.isEmpty)
    }

    var body: some View {
        ServerForm(title: "New Virtual Machine", submitLabel: created == nil ? "Create" : "Try Again", shownFields: VMFields.shown, canSubmit: isReady, isLong: true) {
            try await create()
        } fields: { errors in
            if created != nil { Section { Text("The virtual machine was made, but not everything could be added to it. Correct the setting below and try again, or cancel and add it later.").foregroundStyle(.orange) } }
            Section { Picker("System", selection: $guest) { ForEach(Guest.allCases, id: \.self) { Text($0.rawValue).tag($0) } } }
            VMFields(draft: $draft, errors: errors, isNew: true).disabled(created != nil)
            Section {
                Picker("Disk", selection: $storage) { ForEach(Storage.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                if storage == .new { NewZvolFields(name: $disk.text("zvol_name"), size: $disk.number("zvol_volsize"), parents: parents) }
                if storage == .existing {
                    Picker("Zvol", selection: $disk.text("path")) {
                        if disk.text("path").isEmpty { Text("Choose").tag("") }
                        ForEach(zvols, id: \.value) { Text($0.title).tag($0.value) }
                    }
                }
            } header: { Text("Disk") }
            Section("Network") {
                Picker("Connect to", selection: $adapter.text("nic_attach", emptyAsNull: true)) { Text("Nothing").tag(""); ForEach(networks, id: \.self) { Text($0).tag($0) } }
            }
            Section {
                FolderField(title: "/mnt/pool/iso/installer.iso", path: $media, showsFiles: true)
            } header: { Text("Installer") } footer: { Text("Optional. The file must be in a dataset, not directly in a pool.") }
            Section {
                Toggle("Add a display", isOn: $hasDisplay)
                if hasDisplay { LabeledContent("Password") { SecretField("Required", text: $password).multilineTextAlignment(.trailing).accessibilityIdentifier("displayPassword") } }
            } header: { Text("Display") } footer: { Text("Opens in a web browser. Needed to install most systems.") }
            Section { Toggle("Start it now", isOn: $starts) }
        }
        .onChange(of: guest) { _, new in
            let isWindows = new == .windows
            for key in ["hyperv_enlightenments", "trusted_platform_module", "enable_secure_boot"] { draft[key] = .bool(isWindows) }
            draft["time"] = .string(isWindows ? "LOCAL" : "UTC")
            // Windows has no VirtIO drivers of its own.
            disk["type"] = .string(isWindows ? "AHCI" : "VIRTIO")
            adapter["type"] = .string(isWindows ? "E1000" : "VIRTIO")
        }
        .onChange(of: storage) { _, new in disk["create_zvol"] = .bool(new == .new) }
        .onChange(of: draft.text("name")) { old, new in
            // Follows the name until it is given one of its own.
            let name = disk.text("zvol_name")
            let parent = name.contains("/") ? String(name[..<name.lastIndex(of: "/")!]) : parents.first ?? ""
            if name.isEmpty || name == "\(parent)/\(old)" { disk["zvol_name"] = .string("\(parent)/\(new)") }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            parents = (await optional("the datasets") { try await network.fetchFilesystemNames() }) ?? []
            zvols = ((await optional("the volumes") { try await network.fetchDraft("vm.device.disk_choices") })?.values ?? [:]).map { ($0.key, $0.value.string ?? $0.key) }.sorted { $0.1 < $1.1 }
            networks = ((await optional("the networks") { try await network.fetchDraft("vm.device.nic_attach_choices") })?.values ?? [:]).sorted { $0.key < $1.key }.flatMap { $0.value.strings }
            if disk.text("zvol_name").isEmpty, let first = parents.first { disk["zvol_name"] = .string("\(first)/\(draft.text("name"))") }
            if adapter["nic_attach"] == .null, let first = networks.first { adapter["nic_attach"] = .string(first) }
        }
    }

    private func create() async throws {
        let network = TrueNASNetworkManager.shared
        let id: Int64
        if let created { id = created } else {
            id = try await network.createReturningID("vm.create", draft)
            created = id
        }
        var devices: [(DeviceKind, Draft)] = []
        if storage != .none { devices.append((.disk, disk)) }
        if !adapter.text("nic_attach").isEmpty { devices.append((.nic, adapter)) }
        if !media.isEmpty { devices.append((.cdrom, Draft(["path": .string(media)]))) }
        if hasDisplay {
            var display = DeviceKind.display.attributes
            display["password"] = .string(password)
            devices.append((.display, display))
        }
        for (kind, attributes) in devices where !added.contains(kind) {
            let type = ObjectType.device(kind, of: .vm, id: id)
            var device = type.blank
            var all = Draft(device["attributes"].object ?? [:])
            all.values.merge(attributes.values) { $1 }
            device["attributes"] = .object(all.values)
            do { try await network.create("vm.device.create", type.prepare(device)) }
            catch {
                await done()
                throw NetworkError.connectionFailed("\(kind.title): \(error.localizedDescription)")
            }
            added.insert(kind)
        }
        if starts {
            do { try await network.send("vm.start", [id]) } catch { Notices.shared.show("Made, but it did not start: \(error.localizedDescription)"); await done(); return }
        }
        Notices.shared.show("\(draft.text("name")) created")
        await done()
    }
}
