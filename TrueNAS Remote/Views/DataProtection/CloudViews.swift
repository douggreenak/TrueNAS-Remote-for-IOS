import SwiftUI

/// What `cloudsync.providers` says about a cloud service.
nonisolated struct CloudProvider: Decodable, Identifiable, Sendable {
    nonisolated struct Property: Decodable, Sendable { let property: String }
    let name: String
    let title: String
    let credentialsOauth: String?
    let buckets: Bool
    let bucketTitle: String?
    let taskSchema: [Property]
    var id: String { name }
    func takes(_ property: String) -> Bool { taskSchema.contains { $0.property == property } }
}

/// One thing a cloud service needs to sign in.
struct CloudField {
    enum Kind { case text, secret, number, long, toggle, key, choice([String]) }
    let key: String
    let title: String
    var kind = Kind.text
    var isRequired = true
    var initial = JSONValue.string("")

    /// Whether something the service needs has not been filled in. A toggle always has a value.
    func isMissing(in provider: Draft) -> Bool {
        guard isRequired else { return false }
        switch kind {
        case .toggle: return false
        case .number, .key: return provider[key].int == nil
        case .text, .secret, .long, .choice: return provider.text(key).isEmpty
        }
    }

    static func fields(of provider: String) -> [CloudField] {
        func optional(_ key: String, _ title: String) -> CloudField { CloudField(key: key, title: title, isRequired: false) }
        let token = [CloudField(key: "token", title: "Access token (JSON)", kind: .long), optional("client_id", "Client ID"),
                     CloudField(key: "client_secret", title: "Client secret", kind: .secret, isRequired: false)]
        switch provider {
        case "S3":
            return [CloudField(key: "access_key_id", title: "Access key"), CloudField(key: "secret_access_key", title: "Secret key", kind: .secret),
                    optional("endpoint", "Endpoint"), optional("region", "Region"),
                    CloudField(key: "skip_region", title: "Service has no regions", kind: .toggle, initial: .bool(false)),
                    CloudField(key: "signatures_v2", title: "Old signatures (V2)", kind: .toggle, initial: .bool(false))]
        case "STORJ_IX":
            return [CloudField(key: "access_key_id", title: "Access key"), CloudField(key: "secret_access_key", title: "Secret key", kind: .secret)]
        case "B2":        return [CloudField(key: "account", title: "Key ID"), CloudField(key: "key", title: "Application key", kind: .secret)]
        case "AZUREBLOB": return [CloudField(key: "account", title: "Account"), CloudField(key: "key", title: "Key", kind: .secret), optional("endpoint", "Endpoint")]
        case "GOOGLE_CLOUD_STORAGE": return [CloudField(key: "service_account_credentials", title: "Service account key (JSON)", kind: .long)]
        case "FTP", "SFTP":
            let isSFTP = provider == "SFTP"
            return [CloudField(key: "host", title: "Host"), CloudField(key: "port", title: "Port", kind: .number, initial: .int(isSFTP ? 22 : 21)),
                    CloudField(key: "user", title: "Username"), CloudField(key: "pass", title: "Password", kind: .secret, isRequired: false, initial: isSFTP ? .null : .string(""))]
                + (isSFTP ? [CloudField(key: "private_key", title: "Key pair", kind: .key, isRequired: false, initial: .null)] : [])
        case "MEGA":      return [CloudField(key: "user", title: "Username"), CloudField(key: "pass", title: "Password", kind: .secret)]
        case "HTTP":      return [CloudField(key: "url", title: "Address")]
        case "WEBDAV":
            return [CloudField(key: "url", title: "Address"), CloudField(key: "vendor", title: "Service", kind: .choice(["NEXTCLOUD", "OWNCLOUD", "SHAREPOINT", "OTHER"]), initial: .string("OTHER")),
                    CloudField(key: "user", title: "Username"), CloudField(key: "pass", title: "Password", kind: .secret)]
        case "HUBIC":     return [token[0]]
        case "GOOGLE_DRIVE": return token + [optional("team_drive", "Shared drive ID")]
        case "PCLOUD":    return token + [optional("hostname", "Host")]
        case "ONEDRIVE":
            return token + [CloudField(key: "drive_type", title: "Drive type", kind: .choice(["PERSONAL", "BUSINESS", "DOCUMENT_LIBRARY"]), initial: .string("PERSONAL")),
                            CloudField(key: "drive_id", title: "Drive ID")]
        case "OPENSTACK_SWIFT":
            return [CloudField(key: "user", title: "Username"), CloudField(key: "key", title: "Key", kind: .secret), CloudField(key: "auth", title: "Sign-in address"),
                    optional("domain", "Domain"), optional("tenant", "Tenant"), optional("region", "Region"),
                    CloudField(key: "auth_version", title: "", kind: .text, isRequired: false, initial: .null), CloudField(key: "endpoint_type", title: "", kind: .text, isRequired: false, initial: .null)]
        default:          return token   // Box, Dropbox, Google Photos, Yandex
        }
    }

    static func blank(_ provider: String) -> JSONValue {
        .object(fields(of: provider).reduce(into: ["type": .string(provider)]) { $0[$1.key] = $1.initial })
    }
}

extension ObjectType {
    static let cloudCredential = ObjectType(
        service: "cloudsync.credentials", name: "Cloud Credential", plural: "Cloud Credentials", icon: "cloud",
        explanation: "Accounts that cloud sync and TrueCloud backups use.", shownFields: ["name"],
        blank: Draft(["name": .string(""), "provider": CloudField.blank("S3")]),
        title: { $0.text("name") },
        detail: { ($0["provider"].object?["type"]?.string).map { ["S3": "Amazon S3", "STORJ_IX": "Storj"][$0] ?? $0.replacing("_", with: " ") } ?? "" },
        isValid: { credential in
            let provider = Draft(credential["provider"].object ?? [:])
            return !credential.text("name").isEmpty && !CloudField.fields(of: provider.text("type")).contains { $0.isMissing(in: provider) }
        },
        deletionEffects: { _ in ["The account itself and what it stores are not changed."] })

    static func cloudTask(isBackup: Bool) -> ObjectType {
        var blank = Draft(["description": .string(""), "path": .string(""), "credentials": .null, "attributes": .object(["folder": .string("")]),
                           "schedule": .object(CronSchedule().parameters.mapValues(JSONValue.string)), "snapshot": .bool(false), "exclude": .array([]), "enabled": .bool(true)])
        let extra: [String: JSONValue] = isBackup
            ? ["password": .string(""), "keep_last": .int(7), "transfer_setting": .string("DEFAULT"), "absolute_paths": .bool(false)]
            : ["direction": .string("PUSH"), "transfer_mode": .string("COPY"), "encryption": .bool(false), "filename_encryption": .bool(false),
               "encryption_password": .string(""), "encryption_salt": .string(""), "transfers": .null, "follow_symlinks": .bool(false), "create_empty_src_dirs": .bool(false)]
        blank.values.merge(extra) { $1 }
        return ObjectType(
            service: isBackup ? "cloud_backup" : "cloudsync", name: isBackup ? "TrueCloud Backup" : "Cloud Sync Task", plural: isBackup ? "TrueCloud Backups" : "Cloud Sync Tasks", icon: "cloud",
            shownFields: ["description", "path", "credentials", "bucket", "folder", "password", "keep_last", "encryption_password", "snapshot", "direction", "transfers", "args", "exclude"],
            blank: blank, title: { $0.text("description") },
            isValid: { task in
                let attributes = task["attributes"].object ?? [:]
                return task.text("path").hasPrefix("/") && task["credentials"].int != nil && attributes["bucket"]?.string != ""
                    && (!isBackup || (!task.text("password").isEmpty && (task["keep_last"].int ?? 0) > 0))
                    && (!task.bool("encryption") || !task.text("encryption_password").isEmpty)
            },
            normalize: { task in
                var task = task
                if let credential = task["credentials"].object { task["credentials"] = credential["id"] ?? .null }
                // Both are fixed once a task exists or belong to the server.
                for key in ["job", "locked", "dataset", "relative_path"] + (isBackup ? ["absolute_paths"] : []) { task.values[key] = nil }
                return task
            },
            deletionEffects: { _ in [isBackup ? "No more backups are made. Those already made stay in the cloud, but the app can no longer restore them." : "Files are no longer copied. Nothing already copied is deleted."] })
    }
}

extension TrueNASNetworkManager {
    func fetchCloudProviders() async throws -> [CloudProvider] { try await call(method: "cloudsync.providers", as: [CloudProvider].self) }
}

struct CloudCredentialFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var providers: [CloudProvider] = []
    @State private var keys: [SSHCredential] = []
    @State private var verdict: (isGood: Bool, text: String)?
    @State private var isChecking = false

    var body: some View {
        let provider = $draft.object("provider")
        let type = provider.wrappedValue.text("type")
        let fields = CloudField.fields(of: type).filter { !$0.title.isEmpty }
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            Picker("Service", selection: Binding(get: { type }, set: { draft["provider"] = CloudField.blank($0) })) {
                if !providers.contains(where: { $0.name == type }) { Text(type).tag(type) }
                ForEach(providers) { Text($0.title).tag($0.name) }
            }
        }
        .task {
            providers = (await optional("the cloud providers") { try await TrueNASNetworkManager.shared.fetchCloudProviders() }) ?? []
            keys = ((await optional("the SSH keys") { try await SSHCredential.all() }) ?? []).filter(\.isKeyPair)
        }
        Section {
            ForEach(fields, id: \.key) { field in input(field, provider) }
        } footer: {
            if fields.contains(where: { $0.key == "token" }) {
                Text("This service signs in through a web page, which the app cannot open for you. Make the token in the TrueNAS web interface or with \u{201C}rclone authorize\u{201D}, and paste it here.")
            }
        }
        Section {
            Button(isChecking ? "Checking\u{2026}" : "Check", systemImage: "checkmark.shield") { Task { await check() } }
                .disabled(isChecking || fields.contains { $0.isMissing(in: provider.wrappedValue) })
        } footer: { if let verdict { Text(verdict.text).foregroundStyle(verdict.isGood ? .green : .red) } }
        .onChange(of: draft["provider"]) { verdict = nil }
    }

    @ViewBuilder private func input(_ field: CloudField, _ provider: Binding<Draft>) -> some View {
        let prompt = field.isRequired ? "Required" : "None"
        switch field.kind {
        case .text:   TextSetting(title: field.title, key: field.key, draft: provider, errors: errors, prompt: prompt)
        case .number: NumberSetting(title: field.title, key: field.key, draft: provider, errors: errors, prompt: prompt)
        case .secret: SecretField(field.title, text: provider.text(field.key, emptyAsNull: field.initial == .null))
        case .toggle: Toggle(field.title, isOn: provider.bool(field.key))
        case .long:
            TextField(field.title, text: provider.text(field.key), axis: .vertical)
                .font(.callout.monospaced()).lineLimit(2...8).autocorrectionDisabled().textInputAutocapitalization(.never)
        case .key:    ReferencePicker(title: field.title, key: field.key, draft: provider, options: keys.map { ($0.id, $0.name) }, none: "None")
        case .choice(let choices):
            Picker(field.title, selection: provider.text(field.key)) { ForEach(choices, id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ").capitalized).tag($0) } }
        }
    }

    private func check() async {
        struct Verdict: Decodable { let valid: Bool; let error: String?; let excerpt: String? }
        isChecking = true
        defer { isChecking = false }
        do {
            let answer = try await TrueNASNetworkManager.shared.call(method: "cloudsync.credentials.verify",
                                                                     params: JSONSerialization.data(withJSONObject: [draft["provider"].any]), as: Verdict.self)
            verdict = (answer.valid, answer.valid ? "The service accepted it." : answer.excerpt ?? answer.error ?? "The service refused it.")
        } catch { verdict = (false, error.localizedDescription) }
    }
}

struct CloudTaskFields: View {
    let isBackup: Bool
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var providers: [CloudProvider] = []
    @State private var credentials: [Draft] = []
    @State private var buckets: [String] = []
    @State private var problem: String?
    @State private var isBrowsing = false

    private var provider: CloudProvider? {
        let type = credentials.first { $0["id"] == draft["credentials"] }?["provider"].object?["type"]?.string
        return providers.first { $0.name == type }
    }

    var body: some View {
        let attributes = $draft.object("attributes")
        let isPush = isBackup || draft.text("direction") == "PUSH"
        Section {
            ValidatedField(key: "description", errors: errors) { TextField("Description", text: $draft.text("description")).accessibilityIdentifier("description") }
            if !isBackup {
                ValidatedField(key: "direction", errors: errors) {
                    Picker("Direction", selection: Binding(get: { draft.text("direction") }, set: { draft["direction"] = .string($0); if $0 == "PULL" { draft["snapshot"] = .bool(false) } })) {
                        Text("Send to the cloud").tag("PUSH"); Text("Fetch from the cloud").tag("PULL")
                    }
                }
                Picker("Method", selection: Binding(get: { draft.text("transfer_mode") }, set: { draft["transfer_mode"] = .string($0); if $0 == "MOVE" { draft["snapshot"] = .bool(false) } })) {
                    Text("Copy").tag("COPY"); Text("Sync").tag("SYNC"); Text("Move").tag("MOVE")
                }
            }
            ValidatedField(key: "path", errors: errors) { FolderField(title: "/mnt/pool/folder", path: $draft.text("path")) }
            Toggle("Enabled", isOn: $draft.bool("enabled"))
        } footer: {
            if !isBackup {
                switch draft.text("transfer_mode") {
                case "SYNC": Text("Makes \(isPush ? "the cloud folder" : "the folder on this server") the same as the other. Files that are not in the source are deleted from it.").foregroundStyle(.orange)
                case "MOVE": Text("Files are deleted from \(isPush ? "this server" : "the cloud") once copied.").foregroundStyle(.orange)
                default:     Text("Adds new and changed files. Nothing is deleted.")
                }
            }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            providers = (await optional("the cloud providers") { try await network.fetchCloudProviders() }) ?? []
            do { credentials = try await network.call(method: "cloudsync.credentials.query", as: [Draft].self) } catch { problem = error.localizedDescription }
        }
        .task(id: "\(draft.text("credentials")) \(provider?.name ?? "")") { await readBuckets() }
        Section {
            ValidatedField(key: "credentials", errors: errors) {
                ReferencePicker(title: "Account", key: "credentials", draft: $draft,
                                options: credentials.filter { !isBackup || $0["provider"].object?["type"]?.string == "STORJ_IX" }.map { ($0["id"].int ?? 0, $0.text("name")) })
            }
            if provider?.buckets == true {
                ValidatedField(key: "bucket", errors: errors) {
                    if buckets.isEmpty { TextSetting(title: provider?.bucketTitle ?? "Bucket", key: "bucket", draft: attributes, errors: FormErrors(), prompt: "Required") }
                    else { NamePicker(title: provider?.bucketTitle ?? "Bucket", names: buckets, name: attributes.text("bucket")) }
                }
            }
            if provider != nil {
                HStack {
                    TextSetting(title: "Folder", key: "folder", draft: attributes, errors: errors, prompt: "/")
                    Button("Browse Cloud", systemImage: "folder") { isBrowsing = true }.labelStyle(.iconOnly).buttonStyle(.borderless)
                        .disabled(provider?.buckets == true && attributes.wrappedValue.text("bucket").isEmpty)
                        // Here, not on the section: each row of a section would try to open it.
                        .sheet(isPresented: $isBrowsing) { CloudFolderPicker(task: draft, folder: attributes.text("folder")) }
                }
            }
            if provider?.takes("storage_class") == true {
                Picker("Storage class", selection: attributes.text("storage_class")) {
                    Text("Default").tag("")
                    ForEach(["STANDARD", "REDUCED_REDUNDANCY", "STANDARD_IA", "ONEZONE_IA", "INTELLIGENT_TIERING", "GLACIER", "GLACIER_IR", "DEEP_ARCHIVE"], id: \.self) {
                        Text($0.replacingOccurrences(of: "_", with: " ").capitalized).tag($0)
                    }
                }
            }
        } header: { Text("Cloud") } footer: {
            if let problem { Text(problem).foregroundStyle(.red) }
            else if isBackup { Text("TrueCloud uses Storj accounts. Add one under Credentials, Cloud.") }
        }
        ScheduleEditor(schedule: $draft.schedule)
        if isBackup {
            Section {
                ValidatedField(key: "password", errors: errors) { SecretField("Password", text: $draft.text("password")) }
                NumberSetting(title: "Backups to keep", key: "keep_last", draft: $draft, errors: errors, prompt: "Required")
                Picker("Speed", selection: $draft.text("transfer_setting")) { Text("Normal").tag("DEFAULT"); Text("Faster").tag("PERFORMANCE"); Text("Fast storage").tag("FAST_STORAGE") }
            } header: { Text("Backup") } footer: { Text("Backups are encrypted with the password. Without it they cannot be restored.") }
        } else {
            Section {
                Toggle("Encrypt files in the cloud", isOn: $draft.bool("encryption"))
                if draft.bool("encryption") {
                    ValidatedField(key: "encryption_password", errors: errors) { SecretField("Password", text: $draft.text("encryption_password")) }
                    SecretField("Salt", text: $draft.text("encryption_salt"))
                    Toggle("Encrypt file names too", isOn: $draft.bool("filename_encryption"))
                }
            } header: { Text("Encryption") } footer: { if draft.bool("encryption") { Text("Keep the password and salt somewhere safe. Without them the files cannot be read.") } }
        }
        StringListSection(title: "Leave Out", prompt: "*.tmp", footer: "Files and folders matching these are skipped.", items: $draft.strings("exclude"))
        Section("Advanced") {
            if isPush, draft.text("transfer_mode") != "MOVE" {
                ValidatedField(key: "snapshot", errors: errors) { Toggle("Copy from a snapshot", isOn: $draft.bool("snapshot")) }
            }
            if !isBackup {
                NumberSetting(title: "Files at once", key: "transfers", draft: $draft, errors: errors)
                Toggle("Follow symbolic links", isOn: $draft.bool("follow_symlinks"))
                Toggle("Create empty folders", isOn: $draft.bool("create_empty_src_dirs"))
            }
        }
    }

    private func readBuckets() async {
        buckets = []
        guard let provider, let id = draft["credentials"].int else { return }
        // Services without buckets refuse the setting, and the others need it.
        var attributes = draft["attributes"].object ?? [:]
        if provider.buckets, attributes["bucket"] == nil { attributes["bucket"] = .string("") }
        if !provider.buckets { attributes["bucket"] = nil }
        if attributes != draft["attributes"].object { draft["attributes"] = .object(attributes) }
        guard provider.buckets else { return }
        do {
            buckets = try await TrueNASNetworkManager.shared.call(method: "cloudsync.list_buckets", params: JSONSerialization.data(withJSONObject: [id]), as: [CloudItem].self).map(\.name)
            problem = nil
        } catch is CancellationError {} catch { problem = "Could not list the buckets, so type the name. \(error.localizedDescription)" }
    }
}

nonisolated struct CloudItem: Decodable, Sendable {
    let name: String
    let isDir: Bool
    // These come capitalized, as rclone writes them.
    init(from decoder: Decoder) throws {
        let values = try Draft(from: decoder)
        name = values["Name"].string ?? values["name"].string ?? ""
        isDir = values["IsDir"].bool ?? values["isDir"].bool ?? false
    }
}

private struct CloudFolderPicker: View {
    let task: Draft
    @Binding var folder: String
    @Environment(\.dismiss) private var dismiss
    @State private var here = ""
    @State private var folders: [String]?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                if !here.isEmpty { Button { here = here.split(separator: "/").dropLast().joined(separator: "/") } label: { Label("Up", systemImage: "arrow.up") } }
                ForEach(folders ?? [], id: \.self) { name in
                    Button { here = here.isEmpty ? name : "\(here)/\(name)" } label: { Label { Text(name).foregroundStyle(Color.primary) } icon: { Image(systemName: "folder") } }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                else if folders == nil { ProgressView() }
                else if folders?.isEmpty == true { Text("No folders inside").foregroundStyle(.secondary) }
            }
            .tightTop()
            .navigationTitle(here.isEmpty ? "Cloud" : (here as NSString).lastPathComponent)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Choose") { folder = here; dismiss() } }
            }
            .task(id: here) { await load() }
        }
        .onAppear { here = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
    }

    private func load() async {
        folders = nil
        problem = nil
        var query = Draft(["credentials": task["credentials"]])
        for key in ["encryption", "filename_encryption", "encryption_password", "encryption_salt"] where task.has(key) { query[key] = task[key] }
        var attributes = task["attributes"].object ?? [:]
        attributes["folder"] = .string(here)
        query["attributes"] = .object(attributes)
        do {
            folders = try await TrueNASNetworkManager.shared.call(method: "cloudsync.list_directory", params: JSONSerialization.data(withJSONObject: [query.any]), as: [CloudItem].self)
                .filter(\.isDir).map(\.name).sorted()
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
}

/// Makes a task that copies the other way.
struct CloudRestoreForm: View {
    let task: CloudSyncTask
    let saved: () async -> Void
    @State private var draft: Draft

    init(task: CloudSyncTask, saved: @escaping () async -> Void) {
        self.task = task
        self.saved = saved
        _draft = State(initialValue: Draft(["description": .string("Restore \(task.description)"), "transfer_mode": .string("COPY"), "path": .string("")]))
    }

    var body: some View {
        ServerForm(title: "Restore", submitLabel: "Create Task", shownFields: ["description", "path"],
                   canSubmit: draft.text("path").hasPrefix("/mnt/") && !draft.text("description").isEmpty, isLong: true) {
            try await TrueNASNetworkManager.shared.update("cloudsync.restore", id: task.id, draft)
            Notices.shared.show("Restore task created")
            await saved()
        } fields: { errors in
            Section {
                TextSetting(title: "Task name", key: "description", draft: $draft, errors: errors, prompt: "Required")
                Picker("Method", selection: $draft.text("transfer_mode")) { Text("Copy").tag("COPY"); Text("Sync").tag("SYNC") }
                ValidatedField(key: "path", errors: errors) { FolderField(title: "/mnt/pool/restored", path: $draft.text("path")) }
            } footer: {
                if draft.text("transfer_mode") == "SYNC" { Text("Files in the folder that are not in the cloud are deleted.").foregroundStyle(.orange) }
                else { Text("Makes a task that copies the other way. It starts turned off: look it over, turn it on, then run it.") }
            }
        }
    }
}

// MARK: - TrueCloud backups

struct CloudBackupList: View {
    @Binding var isAdding: Bool
    @State private var tasks: [Draft] = []
    @State private var failures = LoadFailures()

    var body: some View {
        ListState(isEmpty: tasks.isEmpty, failures: failures, sections: ["TrueCloud backups"],
                  empty: EmptyText("No TrueCloud Backups", icon: "lock.icloud", detail: "Encrypted backups to Storj, which can be restored file by file."), refresh: load) {
            List(tasks, id: \.["id"].int) { task in
                NavigationLink { CloudBackupView(id: Int(task["id"].int ?? 0), changed: load) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(task.text("description").isEmpty ? task.text("path") : task.text("description")).font(.body.weight(.medium))
                            Spacer()
                            if !task.bool("enabled") { Text("Off").font(.caption).foregroundStyle(.secondary) }
                            else { RunStatusBadge(status: TaskRunStatus(server: task["job"].object?["state"]?.string)) }
                        }
                        Text(task.text("path")).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .background {
            Color.clear.sheet(isPresented: $isAdding) {
                ObjectForm(type: .cloudTask(isBackup: true), object: nil, saved: load) { CloudTaskFields(isBackup: true, draft: $0, errors: $1) }
            }
        }
        .task { await load() }
    }

    private func load() async {
        if let value = failures.value("TrueCloud backups", await attempt { try await TrueNASNetworkManager.shared.call(method: "cloud_backup.query", as: [Draft].self) }) { tasks = value }
    }
}

nonisolated struct CloudSnapshot: Decodable, Identifiable, Sendable {
    let id: String
    let hostname: String
    let time: Date?
    let paths: [String]

    init(from decoder: Decoder) throws {
        let values = try Draft(from: decoder)
        id = values.text("id")
        hostname = values.text("hostname")
        time = values["time"].object?["$date"]?.int.map { Date(timeIntervalSince1970: Double($0) / 1000) }
        paths = values.strings("paths")
    }
}

private struct CloudBackupView: View {
    let id: Int
    let changed: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var task: Draft?
    @State private var snapshots: [CloudSnapshot]?
    @State private var snapshotProblem: String?
    @State private var isRunning = false
    @State private var isEditing = false
    @State private var restoring: CloudSnapshot?
    @State private var pending: PendingAction?
    @State private var problem: String?
    private let network = TrueNASNetworkManager.shared

    var body: some View {
        List {
            if let task {
                Section {
                    LabeledContent("Folder", value: task.text("path"))
                    LabeledContent("Account", value: task["credentials"].object?["name"]?.string ?? "")
                    LabeledContent("Keeps", value: "\(task.text("keep_last")) backups")
                    LabeledContent("Enabled", value: task.bool("enabled") ? "Yes" : "No")
                }
                Section {
                    Button("Back Up Now", systemImage: "play") { run(isTest: false) }
                    Button("Test Without Copying", systemImage: "testtube.2") { run(isTest: true) }
                }
                .requires("cloud_backup.sync")
                .disabled(isRunning)
            }
            Section {
                if let snapshotProblem { Text(snapshotProblem).foregroundStyle(.red) }
                else if let snapshots {
                    if snapshots.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                    ForEach(snapshots) { snapshot in
                        Button { restoring = snapshot } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(snapshot.time?.formatted(date: .abbreviated, time: .shortened) ?? snapshot.id).foregroundStyle(Color.primary)
                                Text(snapshot.hostname).font(.caption).foregroundStyle(Color.secondary)
                            }
                        }
                        .requires("cloud_backup.restore")
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                pending = PendingAction(title: "Delete Backup", target: snapshot.time?.formatted() ?? snapshot.id, effects: ["Files can no longer be restored from it."], button: "Delete") {
                                    act("Delete backup", "cloud_backup.delete_snapshot", [id, snapshot.id])
                                }
                            }
                            .requires("cloud_backup.delete_snapshot")
                        }
                    }
                } else { ProgressView() }
            } header: { Text("Backups") } footer: { if snapshots?.isEmpty == false { Text("Tap one to restore from it.") } }
        }
        .tightTop()
        .navigationTitle(task?.text("description") ?? "TrueCloud Backup")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Task Actions", systemImage: "ellipsis") {
                    Button("Edit", systemImage: "pencil") { isEditing = true }.requires("cloud_backup.update")
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        pending = PendingAction(title: "Delete TrueCloud Backup", target: task?.text("description") ?? "",
                                                effects: ObjectType.cloudTask(isBackup: true).deletionEffects(Draft()), button: "Delete") {
                            Task {
                                do { try await network.remove("cloud_backup.delete", id: id); await changed(); dismiss() } catch { problem = error.localizedDescription }
                            }
                        }
                    }
                    .requires("cloud_backup.delete")
                }
            }
        }
        .confirmation($pending)
        .sheet(isPresented: $isEditing) {
            let type = ObjectType.cloudTask(isBackup: true)
            ObjectForm(type: type, object: task.map(type.normalize), saved: load) { CloudTaskFields(isBackup: true, draft: $0, errors: $1) }
        }
        .background { Color.clear.sheet(item: $restoring) { CloudBackupRestoreForm(id: id, snapshot: $0) } }
        .errorAlert($problem)
        .task { await load() }
    }

    private func run(isTest: Bool) {
        isRunning = true
        act(isTest ? "Test backup" : "TrueCloud backup", "cloud_backup.sync", [id, ["dry_run": isTest]])
    }

    private func act(_ title: String, _ method: String, _ params: [Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: params) else { return }
        Task {
            do { try await network.runJob(method, data, title: title); Notices.shared.show("\(title) finished") } catch { problem = error.localizedDescription }
            isRunning = false
            await load()
        }
    }

    private func load() async {
        do { task = try await network.fetchDraft("cloud_backup", id: id) } catch is CancellationError { return } catch { problem = error.localizedDescription }
        do {
            snapshots = try await network.call(method: "cloud_backup.list_snapshots", params: JSONSerialization.data(withJSONObject: [id]), as: [CloudSnapshot].self)
                .sorted { ($0.time ?? .distantPast) > ($1.time ?? .distantPast) }
            snapshotProblem = nil
        } catch is CancellationError {} catch { snapshotProblem = error.localizedDescription }
        await changed()
    }
}

struct CloudBackupRestoreForm: View {
    let id: Int
    let snapshot: CloudSnapshot
    @State private var folder: String
    @State private var destination = ""
    @State private var items: [Draft]?
    @State private var chosen: Set<String> = []
    @State private var problem: String?

    /// restic matches a bare name at any depth, and reads some characters as wildcards.
    static func pattern(_ name: String) -> String {
        "/" + name.map { "*?[]\\".contains($0) ? "\\\($0)" : String($0) }.joined()
    }

    init(id: Int, snapshot: CloudSnapshot) {
        self.id = id
        self.snapshot = snapshot
        _folder = State(initialValue: snapshot.paths.first ?? "/")
    }

    var body: some View {
        ServerForm(title: "Restore", submitLabel: "Restore", shownFields: ["destination_path"], canSubmit: destination.hasPrefix("/mnt/"), isLong: true) {
            let options: [String: Any] = chosen.isEmpty ? [:] : ["include": chosen.sorted().map(Self.pattern)]
            let params = try JSONSerialization.data(withJSONObject: [id, snapshot.id, folder, destination, options] as [Any])
            try await TrueNASNetworkManager.shared.runJob("cloud_backup.restore", params, title: "Restore from TrueCloud")
            Notices.shared.show("Restore finished")
        } fields: { errors in
            Section {
                ValidatedField(key: "destination_path", errors: errors) { FolderField(title: "/mnt/pool/restored", path: $destination) }
            } header: { Text("Restore Into") } footer: { Text("Files there with the same name are replaced.") }
            Section {
                if !snapshot.paths.contains(folder), folder != "/" {
                    Button("Up", systemImage: "arrow.up") { folder = (folder as NSString).deletingLastPathComponent }
                }
                if let problem { Text(problem).foregroundStyle(.red) } else if items == nil { ProgressView() }
                ForEach(items ?? [], id: \.["path"].string) { item in
                    let name = item.text("name")
                    HStack {
                        Button { if chosen.contains(name) { chosen.remove(name) } else { chosen.insert(name) } } label: {
                            Label { Text(name).foregroundStyle(Color.primary) } icon: { Image(systemName: chosen.contains(name) ? "checkmark.circle.fill" : "circle") }
                        }
                        .buttonStyle(.borderless)
                        Spacer()
                        if item.text("type") == "dir" {
                            Button("Open \(name)", systemImage: "chevron.right") { folder = item.text("path") }.labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                }
            } header: { Text(folder) } footer: { Text(chosen.isEmpty ? "Everything in this folder is restored. Choose some to restore only those." : "\(chosen.count) chosen.") }
        }
        .task(id: folder) {
            items = nil
            chosen = []
            problem = nil
            do {
                items = try await TrueNASNetworkManager.shared.call(method: "cloud_backup.list_snapshot_directory",
                                                                    params: JSONSerialization.data(withJSONObject: [id, snapshot.id, folder] as [Any]), as: [Draft].self)
                    .filter { $0.text("path") != folder }
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
}
