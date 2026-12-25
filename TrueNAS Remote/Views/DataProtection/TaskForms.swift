import SwiftUI

extension Draft {
    /// The cron fields under "schedule". Others there, such as a time window, are kept.
    var schedule: CronSchedule {
        get {
            let values = self["schedule"].object ?? [:]
            func field(_ key: String, _ missing: String) -> String { values[key]?.string ?? missing }
            return CronSchedule(minute: field("minute", "0"), hour: field("hour", "0"), dom: field("dom", "*"), month: field("month", "*"), dow: field("dow", "*"))
        }
        set {
            var values = self["schedule"].object ?? [:]
            for (key, value) in newValue.parameters { values[key] = .string(value) }
            self["schedule"] = .object(values)
        }
    }
}

extension TrueNASNetworkManager {
    /// One object with all of its settings, for a form.
    func fetchDraft(_ service: String, id: Int) async throws -> Draft {
        let params = try JSONSerialization.data(withJSONObject: [[["id", "=", id]], ["get": true]] as [Any])
        return try await call(method: "\(service).query", params: params, as: Draft.self)
    }

    /// How many snapshots would no longer be deleted on time by a task: after `changes`, or with nil, once it is gone.
    func snapshotsLosingRetention(task: Int, changes: Draft?) async throws -> Int {
        let method = changes == nil ? "delete_will_change_retention_for" : "update_will_change_retention_for"
        let params = try JSONSerialization.data(withJSONObject: [task] + (changes.map { [$0.any] } ?? []) as [Any])
        return try await call(method: "pool.snapshottask.\(method)", params: params, as: [String: [String]].self).values.reduce(0) { $0 + $1.count }
    }
}

// MARK: - Snapshot tasks

struct SnapshotTaskForm: View {
    let task: Draft?
    let saved: () async -> Void
    @State private var draft: Draft
    @State private var datasets: [String] = []
    @State private var losing = 0
    @State private var fixesDates = true

    static let blank = Draft(["dataset": .string(""), "recursive": .bool(false), "exclude": .array([]), "lifetime_value": .int(2), "lifetime_unit": .string("WEEK"),
                              "naming_schema": .string("auto-%Y-%m-%d_%H-%M"), "allow_empty": .bool(true), "enabled": .bool(true),
                              "schedule": .object(["minute": .string("0"), "hour": .string("0"), "dom": .string("*"), "month": .string("*"), "dow": .string("*"),
                                                   "begin": .string("00:00"), "end": .string("23:59")])])

    init(task: Draft?, saved: @escaping () async -> Void) {
        self.task = task
        self.saved = saved
        _draft = State(initialValue: task ?? Self.blank)
    }

    private var changes: Draft { task.map { draft.changes(from: $0) } ?? draft }

    var body: some View {
        ServerForm(title: task == nil ? "New Snapshot Task" : "Edit Snapshot Task", submitLabel: task == nil ? "Create" : "Save",
                   shownFields: ["dataset", "exclude", "lifetime_value", "naming_schema", "enabled"],
                   canSubmit: !changes.isEmpty && !draft.text("dataset").isEmpty && (draft["lifetime_value"].int ?? 0) > 0, isLong: true) {
            var sent = changes
            if task != nil, losing > 0 { sent["fixate_removal_date"] = .bool(fixesDates) }
            _ = try await TrueNASNetworkManager.shared.submit("pool.snapshottask.\(task == nil ? "create" : "update")", id: task?["id"].int, sent)
            Notices.shared.show(task == nil ? "Snapshot task created" : "Changes saved")
            await saved()
        } fields: { errors in
            Section {
                ValidatedField(key: "dataset", errors: errors) { NamePicker(title: "Dataset", names: datasets, name: $draft.text("dataset")) }
                Toggle("Include child datasets", isOn: Binding(get: { draft.bool("recursive") }, set: {
                    draft["recursive"] = .bool($0)
                    // The server refuses exclusions without children.
                    if !$0 { draft["exclude"] = .array([]) }
                }))
                ValidatedField(key: "enabled", errors: errors) { Toggle("Enabled", isOn: $draft.bool("enabled")) }
            }
            if draft.bool("recursive") {
                StringListSection(title: "Except", prompt: "\(draft.text("dataset"))/child", footer: "Child datasets to leave out.", items: $draft.strings("exclude"))
            }
            ScheduleEditor(schedule: $draft.schedule)
            Section {
                ValidatedField(key: "lifetime_value", errors: errors) {
                    HStack {
                        Text("Keep for")
                        Spacer()
                        TextField("2", value: $draft.number("lifetime_value"), format: .number.grouping(.never))
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 60).accessibilityLabel("Keep for")
                        Picker("Unit", selection: $draft.text("lifetime_unit")) {
                            ForEach(["HOUR", "DAY", "WEEK", "MONTH", "YEAR"], id: \.self) { Text($0.capitalized + "s").tag($0) }
                        }
                        .labelsHidden()
                    }
                }
                Toggle("Even if nothing changed", isOn: $draft.bool("allow_empty"))
                ValidatedField(key: "naming_schema", errors: errors) {
                    TextSetting(title: "Name", key: "naming_schema", draft: $draft, errors: FormErrors(), prompt: "auto-%Y-%m-%d_%H-%M")
                }
            } header: { Text("Snapshots") } footer: { Text("The name must hold the date and time: %Y, %m, %d, %H and %M.") }
            if losing > 0 { RetentionChoice(count: losing, fixesDates: $fixesDates) }
        }
        .task {
            let all = (await optional("the datasets") { try await TrueNASNetworkManager.shared.fetchDatasets() }) ?? []
            datasets = (Dataset.unlockedNames(in: all, of: .filesystem) + Dataset.unlockedNames(in: all, of: .volume)).sorted()
        }
        .task(id: changes) {
            guard let id = task?["id"].int, !changes.isEmpty else { losing = 0; return }
            // Waits for typing to pause.
            guard (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
            let count = await optional("what this does to existing snapshots") { try await TrueNASNetworkManager.shared.snapshotsLosingRetention(task: Int(id), changes: changes) }
            if !Task.isCancelled { losing = count ?? 0 }
        }
    }
}

/// What becomes of snapshots that a task would have deleted.
private struct RetentionChoice: View {
    let count: Int
    @Binding var fixesDates: Bool
    var body: some View {
        Section {
            Toggle("Still delete them on time", isOn: $fixesDates)
        } header: { Text("Existing Snapshots") } footer: {
            Text("\(count) existing snapshot\(count == 1 ? "" : "s") would no longer be deleted by this task. \(fixesDates ? "Each keeps the date it was due to be deleted." : "They stay until you delete them.")")
        }
    }
}

struct SnapshotTaskDeletion: View {
    let task: SnapshotTask
    let saved: () async -> Void
    @State private var losing: Int?
    @State private var problem: String?
    @State private var fixesDates = true

    var body: some View {
        ServerForm(title: "Delete Snapshot Task", submitLabel: "Delete", shownFields: [], canSubmit: losing != nil || problem != nil) {
            try await TrueNASNetworkManager.shared.send("pool.snapshottask.delete", [task.id, ["fixate_removal_date": fixesDates && losing != 0]])
            Notices.shared.show("Snapshot task deleted")
            await saved()
        } fields: { _ in
            Section { Text("No more snapshots of \(task.dataset) are taken by this task. Snapshots it already took are not deleted now.") }
            if let losing { if losing > 0 { RetentionChoice(count: losing, fixesDates: $fixesDates) } }
            else if let problem { Section { Text(problem).foregroundStyle(.red) } }
            else { Section { ProgressView() } }
        }
        .task {
            do { losing = try await TrueNASNetworkManager.shared.snapshotsLosingRetention(task: task.id, changes: nil) }
            catch { problem = error.localizedDescription }
        }
    }
}

/// Picks one of several names. The current one stays even if it is not among them.
struct NamePicker: View {
    let title: String
    let names: [String]
    @Binding var name: String
    var body: some View {
        Picker(title, selection: $name) {
            if name.isEmpty { Text("Choose").tag("") }
            ForEach(names + (name.isEmpty || names.contains(name) ? [] : [name]), id: \.self) { Text($0).tag($0) }
        }
    }
}

// MARK: - Rsync

extension ObjectType {
    static let rsync = ObjectType(
        service: "rsynctask", name: "Rsync Task", plural: "Rsync Tasks", icon: "arrow.left.arrow.right",
        shownFields: ["path", "user", "remotehost", "remotemodule", "remotepath", "remoteport", "ssh_credentials", "extra", "desc"],
        blank: Draft(["path": .string(""), "user": .string(""), "mode": .string("SSH"), "direction": .string("PUSH"), "desc": .string(""),
                      "remotehost": .null, "remoteport": .null, "remotemodule": .null, "remotepath": .string(""), "ssh_credentials": .null,
                      "schedule": .object(CronSchedule().parameters.mapValues(JSONValue.string)), "recursive": .bool(true), "times": .bool(true),
                      "compress": .bool(true), "archive": .bool(false), "delete": .bool(false), "quiet": .bool(false), "preserveperm": .bool(false),
                      "preserveattr": .bool(false), "delayupdates": .bool(true), "extra": .array([]), "enabled": .bool(true), "validate_rpath": .bool(true)]),
        title: { $0.text("path") },
        isValid: { task in
            guard task.text("path").hasPrefix("/mnt/"), !task.text("user").isEmpty else { return false }
            if task.text("mode") == "MODULE" { return !task.text("remotehost").isEmpty && !task.text("remotemodule").isEmpty }
            return !task.text("remotepath").isEmpty && (task["ssh_credentials"].int != nil || !task.text("remotehost").isEmpty)
        },
        normalize: { task in
            var task = task
            if let connection = task["ssh_credentials"].object { task["ssh_credentials"] = connection["id"] ?? .null }
            for key in ["locked", "job", "dataset", "relative_path"] { task.values[key] = nil }
            return task
        },
        deletionEffects: { _ in ["Files are no longer copied. Nothing already copied is deleted."] })
}

struct RsyncFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var connections: [(id: Int64, title: String)] = []

    var body: some View {
        let isModule = draft.text("mode") == "MODULE"
        Section {
            ValidatedField(key: "path", errors: errors) { FolderField(title: "/mnt/pool/folder", path: $draft.text("path")) }
            ValidatedField(key: "user", errors: errors) { AccountPicker(title: "Run as", key: "user", draft: $draft, include: { _ in true }) }
            Picker("Direction", selection: $draft.text("direction")) { Text("Send to the other server").tag("PUSH"); Text("Fetch from it").tag("PULL") }
            ValidatedField(key: "desc", errors: errors) { TextField("Description", text: $draft.text("desc")) }
            Toggle("Enabled", isOn: $draft.bool("enabled"))
        }
        .task { connections = await SSHCredential.connections() }
        Section("Other Server") {
            Picker("Connect with", selection: Binding(get: { draft.text("mode") }, set: { mode in
                draft["mode"] = .string(mode)
                if mode == "MODULE" { draft["ssh_credentials"] = .null }
            })) { Text("SSH").tag("SSH"); Text("Rsync module").tag("MODULE") }
            if isModule {
                TextSetting(title: "Host", key: "remotehost", draft: $draft, errors: errors, prompt: "Required", emptyAsNull: true)
                TextSetting(title: "Module", key: "remotemodule", draft: $draft, errors: errors, prompt: "Required", emptyAsNull: true)
            } else {
                ValidatedField(key: "ssh_credentials", errors: errors) {
                    ReferencePicker(title: "Connection", key: "ssh_credentials", draft: $draft, options: connections, none: "The user\u{2019}s own key")
                }
                if draft["ssh_credentials"].int == nil {
                    TextSetting(title: "Host", key: "remotehost", draft: $draft, errors: errors, prompt: "user@host", emptyAsNull: true)
                    NumberSetting(title: "Port", key: "remoteport", draft: $draft, errors: errors, prompt: "22")
                }
                TextSetting(title: "Folder", key: "remotepath", draft: $draft, errors: errors, prompt: "Required")
                if draft.has("validate_rpath") { Toggle("Check that the folder exists", isOn: $draft.bool("validate_rpath")) }
            }
        }
        ScheduleEditor(schedule: $draft.schedule)
        Section {
            Toggle("Include subfolders", isOn: $draft.bool("recursive"))
            Toggle("Delete files missing from the source", isOn: $draft.bool("delete"))
            Toggle("Compress while copying", isOn: $draft.bool("compress"))
            Toggle("Keep times", isOn: $draft.bool("times"))
            Toggle("Keep permissions", isOn: $draft.bool("preserveperm"))
            Toggle("Keep extended attributes", isOn: $draft.bool("preserveattr"))
            Toggle("Archive", isOn: $draft.bool("archive"))
            Toggle("Replace files only at the end", isOn: $draft.bool("delayupdates"))
            Toggle("Log errors only", isOn: $draft.bool("quiet"))
        } header: { Text("Options") } footer: {
            if draft.bool("delete") {
                Text("Files that are not in the source are deleted from \(draft.text("direction") == "PUSH" ? "the other server" : draft.text("path")).").foregroundStyle(.orange)
            }
        }
        StringListSection(title: "More Options", prompt: "--exclude=*.tmp", footer: "Passed to rsync as they are.", items: $draft.strings("extra"))
    }
}

// MARK: - VMware

extension ObjectType {
    static let vmware = ObjectType(
        service: "vmware", name: "VMware Snapshot", plural: "VMware Snapshots", icon: "square.stack.3d.up",
        explanation: "VMware pauses its virtual machines while snapshots of the dataset are taken, so that they are in order.",
        shownFields: ["hostname", "username", "password", "datastore", "filesystem"],
        blank: Draft(["hostname": .string(""), "username": .string(""), "password": .string(""), "datastore": .string(""), "filesystem": .string("")]),
        title: { "\($0.text("datastore")) on \($0.text("hostname"))" },
        detail: { entry in
            let state = entry["state"].object ?? [:]
            return entry.text("filesystem") + (state["state"]?.string == "ERROR" ? "\n\(state["error"]?.string ?? "The last snapshot failed.")" : "")
        },
        isValid: { entry in ["hostname", "username", "password", "datastore", "filesystem"].allSatisfy { !entry.text($0).isEmpty } },
        deletionEffects: { _ in ["Snapshots of the dataset are taken without telling VMware. Virtual machines restored from them may be damaged."] })
}

struct VMwareFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var datastores: [String] = []
    @State private var filesystems: [String] = []
    @State private var isLooking = false
    @State private var problem: String?

    var body: some View {
        Section {
            TextSetting(title: "Host", key: "hostname", draft: $draft, errors: errors, prompt: "Required")
            TextSetting(title: "Username", key: "username", draft: $draft, errors: errors, prompt: "Required")
            ValidatedField(key: "password", errors: errors) { SecretField("Password", text: $draft.text("password")) }
            Button(isLooking ? "Connecting\u{2026}" : "Find Datastores", systemImage: "magnifyingglass") { Task { await look() } }
                .disabled(isLooking || ["hostname", "username", "password"].contains { draft.text($0).isEmpty })
        } footer: { if let problem { Text(problem).foregroundStyle(.red) } }
        Section {
            ValidatedField(key: "datastore", errors: errors) { NamePicker(title: "Datastore", names: datastores, name: $draft.text("datastore")) }
            ValidatedField(key: "filesystem", errors: errors) { NamePicker(title: "Dataset", names: filesystems, name: $draft.text("filesystem")) }
        } footer: { Text("The dataset or zvol that holds the datastore.") }
    }

    private func look() async {
        struct Match: Decodable {
            struct Store: Decodable { let name: String; let filesystems: [String] }
            struct Filesystem: Decodable { let name: String }
            let datastores: [Store]
            let filesystems: [Filesystem]
        }
        isLooking = true
        defer { isLooking = false }
        do {
            let login = ["hostname", "username", "password"].reduce(into: [String: String]()) { $0[$1] = draft.text($1) }
            let found = try await TrueNASNetworkManager.shared.call(method: "vmware.match_datastores_with_datasets",
                                                                    params: JSONSerialization.data(withJSONObject: [login]), as: Match.self)
            datastores = found.datastores.map(\.name)
            filesystems = found.filesystems.map(\.name)
            problem = datastores.isEmpty ? "The host has no datastores." : nil
            if draft.text("datastore").isEmpty, found.datastores.count == 1 { draft["datastore"] = .string(datastores[0]) }
            if draft.text("filesystem").isEmpty, let match = found.datastores.first(where: { $0.name == draft.text("datastore") })?.filesystems.first {
                draft["filesystem"] = .string(match)
            }
        } catch { problem = error.localizedDescription }
    }
}
