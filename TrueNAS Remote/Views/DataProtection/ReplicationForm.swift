import SwiftUI

extension ObjectType {
    static let replication = ObjectType(
        service: "replication", name: "Replication Task", plural: "Replication Tasks", icon: "arrow.triangle.2.circlepath",
        shownFields: ["name", "ssh_credentials", "source_datasets", "target_dataset", "exclude", "periodic_snapshot_tasks", "also_include_naming_schema",
                      "naming_schema", "name_regex", "lifetime_value", "encryption_key", "netcat_active_side", "speed_limit", "retries", "recursive", "direction"],
        blank: Draft(["name": .string(""), "direction": .string("PUSH"), "transport": .string("LOCAL"), "ssh_credentials": .null, "sudo": .bool(false),
                      "source_datasets": .array([]), "target_dataset": .string(""), "recursive": .bool(true), "exclude": .array([]), "properties": .bool(true),
                      "replicate": .bool(false), "encryption": .bool(false), "periodic_snapshot_tasks": .array([]), "naming_schema": .array([]),
                      "also_include_naming_schema": .array([]), "auto": .bool(true), "schedule": .null, "retention_policy": .string("SOURCE"),
                      "readonly": .string("SET"), "allow_from_scratch": .bool(false), "enabled": .bool(true), "retries": .int(5)]),
        title: { $0.text("name") },
        isValid: { task in
            guard !task.text("name").isEmpty, !task.strings("source_datasets").isEmpty, !task.text("target_dataset").isEmpty,
                  task.text("transport") == "LOCAL" || task["ssh_credentials"].int != nil,
                  task.text("retention_policy") != "CUSTOM" || (task["lifetime_value"].int ?? 0) > 0 else { return false }
            if task.bool("encryption"), !task.bool("encryption_inherit"), task.text("encryption_key").isEmpty { return false }
            if !task.text("name_regex").isEmpty { return true }
            if task.text("direction") == "PULL" { return !task.strings("naming_schema").isEmpty && (!task.bool("auto") || task["schedule"].object != nil) }
            let tasks = task["periodic_snapshot_tasks"].array ?? []
            return tasks.isEmpty ? !task.strings("also_include_naming_schema").isEmpty && (!task.bool("auto") || task["schedule"].object != nil) : true
        },
        normalize: { task in
            var task = task
            if let connection = task["ssh_credentials"].object { task["ssh_credentials"] = connection["id"] ?? .null }
            task["periodic_snapshot_tasks"] = .array((task["periodic_snapshot_tasks"].array ?? []).compactMap { $0.object?["id"] ?? ($0.int == nil ? nil : $0) })
            for key in ["state", "job", "has_encrypted_dataset_keys"] { task.values[key] = nil }
            return task
        },
        deletionEffects: { _ in ["Snapshots are no longer copied. Copies already made stay."] })
}

struct ReplicationFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var connections: [(id: Int64, title: String)] = []
    @State private var snapshotTasks: [SnapshotTask] = []
    @State private var local: [String] = []
    @State private var remote: [String] = []
    @State private var problem: String?
    @State private var isReading = false

    private enum Way: Hashable { case local, push, pull }
    private var way: Way { draft.text("transport") == "LOCAL" ? .local : draft.text("direction") == "PULL" ? .pull : .push }
    private var sources: [String] { way == .pull ? remote : local }
    private var targets: [String] { way == .push ? remote : local }

    var body: some View {
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            ValidatedField(key: "direction", errors: errors) {
                Picker("Copy", selection: Binding(get: { way }, set: change)) {
                    Text("Within this server").tag(Way.local)
                    Text("To another server").tag(Way.push)
                    Text("From another server").tag(Way.pull)
                }
            }
            if way != .local {
                ValidatedField(key: "ssh_credentials", errors: errors) {
                    ReferencePicker(title: "Connection", key: "ssh_credentials", draft: $draft, options: connections)
                }
                Toggle("Use sudo on the other server", isOn: $draft.bool("sudo"))
            }
            Toggle("Enabled", isOn: $draft.bool("enabled"))
        } footer: {
            if let problem { Text(problem).foregroundStyle(.red) }
            else if way != .local, connections.isEmpty { Text("Add an SSH connection first, under Credentials.") }
        }
        .task { await load() }
        .task(id: draft["ssh_credentials"]) { await readRemote() }
        Section {
            ForEach(draft.strings("source_datasets"), id: \.self) { Text($0) }
                .onDelete { offsets in
                    var chosen = draft.strings("source_datasets")
                    chosen.remove(atOffsets: offsets)
                    draft["source_datasets"] = .array(chosen.map(JSONValue.string))
                }
            ValidatedField(key: "source_datasets", errors: errors) {
                RowMenu(isReading ? "Reading datasets\u{2026}" : "Add Dataset", systemImage: "plus") {
                    ForEach(sources.filter { !draft.strings("source_datasets").contains($0) }, id: \.self) { name in
                        Button(name) { draft["source_datasets"] = .array((draft.strings("source_datasets") + [name]).map(JSONValue.string)) }
                    }
                }
                .disabled(sources.isEmpty)
            }
            ValidatedField(key: "recursive", errors: errors) {
                Toggle("Include child datasets", isOn: Binding(get: { draft.bool("recursive") }, set: {
                    draft["recursive"] = .bool($0)
                    if !$0 { draft["exclude"] = .array([]); draft["replicate"] = .bool(false) }
                }))
            }
        } header: { Text("From") }
        if draft.bool("recursive"), !draft.bool("replicate") {
            StringListSection(title: "Except", prompt: "pool/dataset/child", footer: "Child datasets to leave out.", items: $draft.strings("exclude"))
        }
        Section {
            ValidatedField(key: "target_dataset", errors: errors) {
                HStack {
                    TextField("pool/backup", text: $draft.text("target_dataset"))
                        .font(.body.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("target")
                    Menu("Choose", systemImage: "list.bullet") { ForEach(targets, id: \.self) { name in Button(name) { draft["target_dataset"] = .string(name) } } }
                        .labelStyle(.iconOnly).disabled(targets.isEmpty)
                }
            }
            Picker("Make it read-only", selection: $draft.text("readonly")) {
                Text("Yes").tag("SET"); Text("It must be already").tag("REQUIRE"); Text("Leave as it is").tag("IGNORE")
            }
            Toggle("Start over if nothing matches", isOn: $draft.bool("allow_from_scratch"))
        } header: { Text("To") } footer: {
            if draft.bool("allow_from_scratch") {
                Text("If the two sides share no snapshot, everything in \(draft.text("target_dataset").isEmpty ? "the destination" : draft.text("target_dataset")) is destroyed and copied again.").foregroundStyle(.orange)
            } else { Text("A dataset that does not exist is created. Changes made in the destination are lost.") }
        }
        snapshots
        timing
        retention
        encryption
        advanced
    }

    @ViewBuilder private var snapshots: some View {
        if way != .pull {
            Section {
                let chosen = draft["periodic_snapshot_tasks"].array ?? []
                if snapshotTasks.isEmpty { Text("No snapshot tasks").foregroundStyle(.secondary) }
                ForEach(snapshotTasks) { task in
                    let id = JSONValue.int(Int64(task.id))
                    Toggle(isOn: Binding(get: { chosen.contains(id) }, set: { draft["periodic_snapshot_tasks"] = .array($0 ? chosen + [id] : chosen.filter { $0 != id }) })) {
                        VStack(alignment: .leading, spacing: 2) { Text(task.dataset); Text(task.schedule).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            } header: { Text("Snapshots From These Tasks") } footer: {
                Text(errors.messages(for: "periodic_snapshot_tasks").joined(separator: "\n")).foregroundStyle(.red)
            }
        }
        StringListSection(title: way == .pull ? "Snapshots Named" : "And Snapshots Named", prompt: "auto-%Y-%m-%d_%H-%M",
                          footer: errors.messages(for: way == .pull ? "naming_schema" : "also_include_naming_schema").joined(separator: "\n"),
                          items: $draft.strings(way == .pull ? "naming_schema" : "also_include_naming_schema"))
    }

    @ViewBuilder private var timing: some View {
        let followsTasks = way != .pull && !(draft["periodic_snapshot_tasks"].array ?? []).isEmpty
        Section {
            Picker("Runs", selection: Binding(get: { !draft.bool("auto") ? 0 : draft["schedule"].object == nil ? 1 : 2 }, set: { new in
                draft["auto"] = .bool(new != 0)
                draft["schedule"] = new == 2 ? .object(CronSchedule().parameters.mapValues(JSONValue.string).merging(["begin": .string("00:00"), "end": .string("23:59")]) { $1 }) : .null
                if new != 2, draft.has("only_matching_schedule") { draft["only_matching_schedule"] = .bool(false) }
            })) {
                Text("Only when I start it").tag(0)
                if followsTasks || (draft.bool("auto") && draft["schedule"].object == nil) { Text("After each snapshot").tag(1) }
                Text("On a schedule").tag(2)
            }
        } footer: {
            if draft.bool("auto"), draft["schedule"].object == nil, !followsTasks { Text("Choose a snapshot task or a schedule.").foregroundStyle(.orange) }
        }
        if draft["schedule"].object != nil { ScheduleEditor(schedule: $draft.schedule) }
    }

    private var retention: some View {
        Section("Copies") {
            Picker("Delete copies", selection: Binding(get: { draft.text("retention_policy") }, set: { new in
                draft["retention_policy"] = .string(new)
                draft["lifetime_value"] = new == "CUSTOM" ? .int(4) : .null
                draft["lifetime_unit"] = new == "CUSTOM" ? .string("WEEK") : .null
                if new != "CUSTOM", draft.has("lifetimes") { draft["lifetimes"] = .array([]) }
            })) { Text("With the original").tag("SOURCE"); Text("After a set time").tag("CUSTOM"); Text("Never").tag("NONE") }
            if draft.text("retention_policy") == "CUSTOM" {
                NumberSetting(title: "Keep for", key: "lifetime_value", draft: $draft, errors: errors, prompt: "Required")
                Picker("Unit", selection: $draft.text("lifetime_unit")) {
                    ForEach(["HOUR", "DAY", "WEEK", "MONTH", "YEAR"], id: \.self) { Text($0.capitalized + "s").tag($0) }
                }
            }
        }
    }

    private var encryption: some View {
        Section {
            Toggle("Encrypt the destination", isOn: Binding(get: { draft.bool("encryption") }, set: { on in
                draft["encryption"] = .bool(on)
                draft["encryption_inherit"] = on ? .bool(false) : .null
                draft["encryption_key_format"] = on ? .string("PASSPHRASE") : .null
                // The server keeps the key in its own settings.
                draft["encryption_key_location"] = on ? .string("$TrueNAS") : .null
                draft["encryption_key"] = .null
            }))
            if draft.bool("encryption") {
                Toggle("Use the parent dataset\u{2019}s key", isOn: Binding(get: { draft.bool("encryption_inherit") }, set: { on in
                    draft["encryption_inherit"] = .bool(on)
                    draft["encryption_key_format"] = on ? .null : .string("PASSPHRASE")
                    draft["encryption_key_location"] = on ? .null : .string("$TrueNAS")
                    draft["encryption_key"] = .null
                }))
                if !draft.bool("encryption_inherit") {
                    Picker("Unlock with", selection: Binding(get: { draft.text("encryption_key_format") }, set: { new in
                        draft["encryption_key_format"] = .string(new)
                        draft["encryption_key"] = new == "HEX" ? .string(Self.newKey()) : .null
                    })) { Text("Passphrase").tag("PASSPHRASE"); Text("Key").tag("HEX") }
                    ValidatedField(key: "encryption_key", errors: errors) {
                        if draft.text("encryption_key_format") == "HEX" {
                            Text(draft.text("encryption_key")).font(.caption.monospaced()).textSelection(.enabled)
                            Button("Copy Key", systemImage: "doc.on.doc") { UIPasteboard.general.string = draft.text("encryption_key") }
                        } else { SecretField("Passphrase", text: $draft.text("encryption_key", emptyAsNull: true)) }
                    }
                }
            }
        } header: { Text("Encryption") } footer: {
            if draft.bool("encryption"), !draft.bool("encryption_inherit") { Text("Keep this somewhere safe. Without it the copy cannot be read if this server is lost.").foregroundStyle(.orange) }
        }
    }

    @ViewBuilder private var advanced: some View {
        Section("Advanced") {
            Toggle("Copy the whole file system exactly", isOn: Binding(get: { draft.bool("replicate") }, set: { on in
                draft["replicate"] = .bool(on)
                guard on else { return }
                draft["recursive"] = .bool(true); draft["exclude"] = .array([]); draft["properties"] = .bool(true)
                draft["retention_policy"] = .string("SOURCE"); draft["lifetime_value"] = .null; draft["lifetime_unit"] = .null
            }))
            if !draft.bool("replicate") { Toggle("Copy dataset settings", isOn: $draft.bool("properties")) }
            if way != .local {
                Picker("Send data over", selection: Binding(get: { draft.text("transport") }, set: { new in
                    draft["transport"] = .string(new)
                    draft["netcat_active_side"] = new == "SSH+NETCAT" ? .string("LOCAL") : .null
                    for key in Self.netcatKeys where draft.has(key) { draft[key] = .null }
                    if new == "SSH+NETCAT" { draft["speed_limit"] = .null; draft["compression"] = .null }
                })) { Text("SSH").tag("SSH"); Text("Netcat (not encrypted)").tag("SSH+NETCAT") }
                if draft.text("transport") == "SSH+NETCAT" {
                    ValidatedField(key: "netcat_active_side", errors: errors) {
                        Picker("Listens for data", selection: $draft.text("netcat_active_side")) { Text("This server").tag("LOCAL"); Text("The other server").tag("REMOTE") }
                    }
                    NumberSetting(title: "Lowest port", key: "netcat_active_side_port_min", draft: $draft, errors: errors)
                    NumberSetting(title: "Highest port", key: "netcat_active_side_port_max", draft: $draft, errors: errors)
                } else {
                    Picker("Compress", selection: $draft.text("compression", emptyAsNull: true)) {
                        Text("No").tag(""); Text("LZ4").tag("LZ4"); Text("pigz").tag("PIGZ"); Text("plzip").tag("PLZIP")
                    }
                    NumberSetting(title: "Limit (bytes a second)", key: "speed_limit", draft: $draft, errors: errors, prompt: "None")
                }
            }
            NumberSetting(title: "Tries", key: "retries", draft: $draft, errors: errors, prompt: "5")
        }
    }

    private static let netcatKeys = ["netcat_active_side_listen_address", "netcat_active_side_port_min", "netcat_active_side_port_max", "netcat_passive_side_connect_address"]

    /// 256 random bits, as ZFS wants them.
    static func newKey() -> String { (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }

    /// Clears what the server refuses for the new way.
    private func change(to new: Way) { Self.change(&draft, isLocal: new == .local, isPull: new == .pull) }

    static func change(_ draft: inout Draft, isLocal: Bool, isPull: Bool) {
        let wasPull = draft.text("direction") == "PULL"
        draft["direction"] = .string(isPull ? "PULL" : "PUSH")
        draft["transport"] = .string(isLocal ? "LOCAL" : draft.text("transport") == "SSH+NETCAT" ? "SSH+NETCAT" : "SSH")
        if isLocal {
            draft["ssh_credentials"] = .null
            draft["sudo"] = .bool(false)
            for key in netcatKeys + ["netcat_active_side", "compression", "speed_limit"] where draft.has(key) { draft[key] = .null }
        }
        if isPull {
            draft["periodic_snapshot_tasks"] = .array([])
            if draft.has("hold_pending_snapshots") { draft["hold_pending_snapshots"] = .bool(false) }
        }
        if isPull != wasPull {
            draft["source_datasets"] = .array([])
            draft["exclude"] = .array([])
            // The same names, under the setting this direction uses.
            let (old, new) = isPull ? ("also_include_naming_schema", "naming_schema") : ("naming_schema", "also_include_naming_schema")
            draft[new] = draft[old].strings.isEmpty && isPull ? .array([.string("auto-%Y-%m-%d_%H-%M")]) : draft[old]
            draft[old] = .array([])
        }
    }

    private func load() async {
        let network = TrueNASNetworkManager.shared
        connections = await SSHCredential.connections()
        snapshotTasks = (await optional("the snapshot tasks") { try await network.fetchSnapshotTasks() }) ?? []
        let all = (await optional("the datasets") { try await network.fetchDatasets() }) ?? []
        local = (Dataset.unlockedNames(in: all, of: .filesystem) + Dataset.unlockedNames(in: all, of: .volume)).sorted()
    }

    private func readRemote() async {
        remote = []
        problem = nil
        guard let id = draft["ssh_credentials"].int else { return }
        isReading = true
        defer { isReading = false }
        do {
            remote = try await TrueNASNetworkManager.shared.call(method: "replication.list_datasets", params: JSONSerialization.data(withJSONObject: ["SSH", id] as [Any]), as: [String].self)
        } catch is CancellationError {} catch { problem = "Could not read the other server\u{2019}s datasets. \(error.localizedDescription)" }
    }
}

/// Makes a task that copies the other way.
struct ReplicationRestoreForm: View {
    let task: ReplicationTask
    let saved: () async -> Void
    @State private var draft: Draft

    init(task: ReplicationTask, saved: @escaping () async -> Void) {
        self.task = task
        self.saved = saved
        _draft = State(initialValue: Draft(["name": .string("Restore \(task.name)"), "target_dataset": .string("")]))
    }

    var body: some View {
        ServerForm(title: "Restore", submitLabel: "Create Task", shownFields: ["name", "target_dataset"],
                   canSubmit: !draft.text("name").isEmpty && !draft.text("target_dataset").isEmpty) {
            try await TrueNASNetworkManager.shared.update("replication.restore", id: task.id, draft)
            Notices.shared.show("Restore task created")
            await saved()
        } fields: { errors in
            Section {
                TextSetting(title: "Task name", key: "name", draft: $draft, errors: errors, prompt: "Required")
                TextSetting(title: "Restore into", key: "target_dataset", draft: $draft, errors: errors, prompt: "pool/restored")
            } footer: {
                Text("Makes a task that copies \(task.targetPath) back. It starts turned off: look it over, turn it on, then run it. Use a new dataset, so that nothing is overwritten.")
            }
        }
    }
}
