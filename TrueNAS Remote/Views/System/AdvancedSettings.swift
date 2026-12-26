import SwiftUI

// MARK: - Automation

extension ObjectType {
    static let cronJob = ObjectType(
        service: "cronjob", name: "Cron Job", plural: "Cron Jobs", icon: "calendar.badge.clock",
        explanation: "Commands the server runs on a schedule.", shownFields: ["command", "user", "description"],
        blank: Draft(["command": .string(""), "user": .string("root"), "description": .string(""), "enabled": .bool(true), "stdout": .bool(true), "stderr": .bool(false),
                      "schedule": .object(CronSchedule().parameters.mapValues(JSONValue.string))]),
        title: { $0.text("description").isEmpty ? $0.text("command") : $0.text("description") },
        detail: { "\($0.schedule.summary), as \($0.text("user"))\($0.bool("enabled") ? "" : ", off")" },
        isValid: { !$0.text("command").isEmpty && !$0.text("user").isEmpty },
        deletionEffects: { ["The server no longer runs “\($0.text("command"))”."] },
        action: ObjectAction(title: "Run Now", icon: "play.fill", method: "cronjob.run"))

    static let initScript = ObjectType(
        service: "initshutdownscript", name: "Script", plural: "Startup Scripts", icon: "scroll",
        explanation: "Commands and scripts that run when the server starts or shuts down.", shownFields: ["command", "script", "timeout", "comment"],
        blank: Draft(["type": .string("COMMAND"), "command": .string(""), "script": .string(""), "when": .string("POSTINIT"), "enabled": .bool(true), "timeout": .int(10), "comment": .string("")]),
        title: { script in [script.text("comment"), script.text("command"), script.text("script")].first { !$0.isEmpty } ?? "Script" },
        detail: { "\(InitScriptFields.when[$0.text("when")] ?? $0.text("when"))\($0.bool("enabled") ? "" : ", off")" },
        isValid: { !$0.text($0.text("type") == "SCRIPT" ? "script" : "command").isEmpty },
        deletionEffects: { _ in ["It no longer runs. A script file itself stays where it is."] })

    static let tunable = ObjectType(
        service: "tunable", name: "Tunable", plural: "Tunables", icon: "slider.horizontal.3",
        explanation: "Kernel and ZFS settings. Wrong values can keep the server from starting.", shownFields: ["var", "value", "comment"],
        blank: Draft(["type": .string("SYSCTL"), "var": .string(""), "value": .string(""), "comment": .string(""), "enabled": .bool(true)]),
        title: { $0.text("var") }, detail: { "\($0.text("value"))\($0.bool("enabled") ? "" : ", off")" },
        isValid: { !$0.text("var").isEmpty && !$0.text("value").isEmpty },
        deletionEffects: { ["\($0.text("var")) goes back to \($0.text("orig_value").isEmpty ? "its default" : $0.text("orig_value"))."] }, isJob: true)
}

struct CronFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    var body: some View {
        Section {
            ValidatedField(key: "command", errors: errors) {
                TextField("Command", text: $draft.text("command"), axis: .vertical).font(.body.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never)
            }
            ValidatedField(key: "user", errors: errors) { AccountPicker(title: "Run as", key: "user", draft: $draft, include: { _ in true }) }
            TextSetting(title: "Description", key: "description", draft: $draft, errors: errors)
            Toggle("Enabled", isOn: $draft.bool("enabled"))
        }
        ScheduleEditor(schedule: $draft.schedule)
        Section {
            // The server's names say what is hidden.
            Toggle("Email the output", isOn: Binding(get: { !draft.bool("stdout") }, set: { draft["stdout"] = .bool(!$0) }))
            Toggle("Email errors", isOn: Binding(get: { !draft.bool("stderr") }, set: { draft["stderr"] = .bool(!$0) }))
        } footer: { Text("Goes to the email address of the user.") }
    }
}

struct InitScriptFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    static let when = ["PREINIT": "Early at startup", "POSTINIT": "After startup", "SHUTDOWN": "At shutdown"]
    var body: some View {
        Section {
            Picker("Runs", selection: $draft.text("type")) { Text("A command").tag("COMMAND"); Text("A script file").tag("SCRIPT") }
            if draft.text("type") == "SCRIPT" {
                ValidatedField(key: "script", errors: errors) { FolderField(title: "/mnt/pool/script.sh", path: $draft.text("script"), showsFiles: true) }
            } else {
                ValidatedField(key: "command", errors: errors) {
                    TextField("Command", text: $draft.text("command"), axis: .vertical).font(.body.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
            }
            Picker("When", selection: $draft.text("when")) { ForEach(["PREINIT", "POSTINIT", "SHUTDOWN"], id: \.self) { Text(Self.when[$0] ?? $0).tag($0) } }
            NumberSetting(title: "Time limit in seconds", key: "timeout", draft: $draft, errors: errors, prompt: "10")
            TextSetting(title: "Description", key: "comment", draft: $draft, errors: errors)
            Toggle("Enabled", isOn: $draft.bool("enabled"))
        } footer: { if draft.text("when") == "PREINIT" { Text("Pools are not there yet, so files on them cannot be used.") } }
    }
}

struct TunableFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    var body: some View {
        let isNew = draft["id"].int == nil
        Section {
            Picker("Type", selection: $draft.text("type")) { Text("Kernel (sysctl)").tag("SYSCTL"); Text("ZFS").tag("ZFS"); Text("Device rule (udev)").tag("UDEV") }.disabled(!isNew)
            TextSetting(title: "Name", key: "var", draft: $draft, errors: errors, prompt: "Required").disabled(!isNew)
            TextSetting(title: "Value", key: "value", draft: $draft, errors: errors, prompt: "Required")
            TextSetting(title: "Description", key: "comment", draft: $draft, errors: errors)
            Toggle("Enabled", isOn: $draft.bool("enabled"))
        } footer: { Text("Applies at once and after every start.") }
    }
}

// MARK: - Advanced

struct ConsoleForm: View {
    @State private var ports: [(value: String, title: String)] = []
    var body: some View {
        ConfigForm(title: "Console", service: "system.advanced", shownFields: ["motd", "login_banner", "serialport"]) { $draft, errors in
            Section {
                Toggle("Show the menu on the console", isOn: $draft.bool("consolemenu"))
                Toggle("Serial console", isOn: $draft.bool("serialconsole"))
                if draft.bool("serialconsole") {
                    ValidatedField(key: "serialport", errors: errors) { NamePicker(title: "Port", names: ports.map(\.value), name: $draft.text("serialport")) }
                    NamePicker(title: "Speed", names: ["9600", "19200", "38400", "57600", "115200"], name: $draft.text("serialspeed"))
                }
            } footer: { if !draft.bool("consolemenu") { Text("Without the menu, anyone at the console must sign in.") } else { Text("Anyone at the console can use the menu without a password.") } }
            Section("Message after Signing In") { ValidatedField(key: "motd", errors: errors) { TextField("None", text: $draft.text("motd"), axis: .vertical) } }
            Section("Message before Signing In") { ValidatedField(key: "login_banner", errors: errors) { TextField("None", text: $draft.text("login_banner"), axis: .vertical) } }
        }
        .task { ports = await TrueNASNetworkManager.shared.fetchChoices("system.advanced.serial_port_choices") }
    }
}

struct SyslogForm: View {
    static let levels = [("F_EMERG", "Emergency"), ("F_ALERT", "Alert"), ("F_CRIT", "Critical"), ("F_ERR", "Error"), ("F_WARNING", "Warning"), ("F_NOTICE", "Notice"), ("F_INFO", "Info"), ("F_DEBUG", "Debug")]
    @State private var certificates: [(id: Int64, title: String)] = []

    var body: some View {
        ConfigForm(title: "System Log", service: "system.advanced", shownFields: ["syslogservers"]) { $draft, errors in
            Section {
                Picker("Least important to keep", selection: $draft.text("sysloglevel")) { ForEach(Self.levels, id: \.0) { Text($0.1).tag($0.0) } }
                Toggle("Use the full host name", isOn: $draft.bool("fqdn_syslog"))
                Toggle("Include the audit log", isOn: $draft.bool("syslog_audit"))
            }
            let servers = Binding(get: { draft["syslogservers"].array?.compactMap { $0.object.map { Draft($0) } } ?? [] },
                                  set: { draft["syslogservers"] = .array($0.map { .object($0.values) }) })
            ForEach(servers.wrappedValue.indices, id: \.self) { i in
                let server = Binding(get: { servers.wrappedValue.indices.contains(i) ? servers.wrappedValue[i] : Draft() }, set: { if servers.wrappedValue.indices.contains(i) { servers.wrappedValue[i] = $0 } })
                Section("Remote Server \(i + 1)") {
                    TextSetting(title: "Host", key: "host", draft: server, errors: errors, prompt: "log.example.com:514")
                    Picker("Over", selection: server.text("transport")) { ForEach(["UDP", "TCP", "TLS"], id: \.self) { Text($0).tag($0) } }
                    if server.wrappedValue.text("transport") == "TLS" { ReferencePicker(title: "Certificate", key: "tls_certificate", draft: server, options: certificates, none: "None") }
                    DestructiveRow("Remove", systemImage: "trash") { servers.wrappedValue.remove(at: i) }
                }
            }
            Section {
                if servers.wrappedValue.count < 2 {
                    Button("Send to a Remote Server", systemImage: "plus") {
                        servers.wrappedValue.append(Draft(["host": .string(""), "transport": .string("UDP"), "tls_certificate": .null]))
                    }
                }
                ForEach(errors.messages(for: "syslogservers"), id: \.self) { Text($0).foregroundStyle(.red) }
            } footer: { Text("Messages over UDP and TCP are not encrypted.") }
        }
        .task {
            certificates = await TrueNASNetworkManager.shared.fetchChoices("system.advanced.syslog_certificate_choices").compactMap { choice in Int64(choice.value).map { ($0, choice.title) } }
        }
    }
}

struct KernelForm: View {
    var body: some View {
        ConfigForm(title: "Kernel", service: "system.advanced", shownFields: ["kernel_extra_options"]) { $draft, errors in
            Section {
                Toggle("Tune settings automatically", isOn: $draft.bool("autotune"))
                Toggle("Keep crash dumps (kdump)", isOn: $draft.bool("kdump_enabled"))
                Toggle("Debug kernel", isOn: $draft.bool("debugkernel"))
                Toggle("Power saving", isOn: $draft.bool("powerdaemon"))
                if draft.has("nvidia") { Toggle("NVIDIA drivers", isOn: $draft.bool("nvidia")) }
            } footer: { Text("Crash dumps and the debug kernel need a restart. The debug kernel is slower.") }
            Section {
                ValidatedField(key: "kernel_extra_options", errors: errors) {
                    TextField("None", text: $draft.text("kernel_extra_options"), axis: .vertical).font(.body.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
            } header: { Text("Extra Boot Options") } footer: { Text("A wrong option can keep the server from starting. You can then choose an older boot environment at the console.").foregroundStyle(.orange) }
        }
    }
}

struct SEDPasswordForm: View {
    @State private var user = "USER"
    @State private var password = ""
    @State private var clears = false
    @State private var isSet: Bool?
    var body: some View {
        ServerForm(title: "Self-Encrypting Disks", submitLabel: "Save", shownFields: ["sed_passwd"], canSubmit: clears || !password.isEmpty, isLong: true) {
            try await TrueNASNetworkManager.shared.updateConfig("system.advanced.update", Draft(["sed_user": .string(user), "sed_passwd": .string(clears ? "" : password)]))
            Notices.shared.show("Settings saved")
        } fields: { errors in
            Section {
                if let isSet { LabeledContent("Password for all disks", value: isSet ? "Set" : "Not set") }
                Picker("ATA user", selection: $user) { Text("User").tag("USER"); Text("Master").tag("MASTER") }
                if !clears { ValidatedField(key: "sed_passwd", errors: errors) { SecretField("New password", text: $password) } }
                if isSet == true { Toggle("Forget the password", isOn: $clears) }
            } footer: {
                Text(clears ? "Disks locked with this password stay locked after the next start." : "Unlocks disks that have no password of their own. This does not change the password on the disks. Keep a copy: without it, their data is lost.")
                    .foregroundStyle(.orange)
            }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            if let current = await optional("the current settings", { try await network.fetchDraft("system.advanced.config").text("sed_user") }), !current.isEmpty { user = current }
            isSet = await optional("whether a password is set") { try await network.call(method: "system.advanced.sed_global_password_is_set", as: Bool.self) }
        }
    }
}

struct GPUForm: View {
    @State private var choices: [(slot: String, title: String, reason: String?)]?
    @State private var chosen: Set<String> = []
    @State private var original: Set<String> = []
    @State private var problem: String?
    var body: some View {
        ServerForm(title: "Isolated GPUs", submitLabel: "Save", shownFields: [], canSubmit: chosen != original, isLong: true) {
            try await TrueNASNetworkManager.shared.send("system.advanced.update_gpu_pci_ids", [chosen.sorted()])
            Notices.shared.show("Restart the server to apply")
        } fields: { _ in
            Section {
                if let problem { Text(problem).foregroundStyle(.red) }
                else if let choices {
                    if choices.isEmpty { Text("No GPUs found").foregroundStyle(.secondary) }
                    ForEach(choices, id: \.slot) { gpu in
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle(gpu.title, isOn: Binding(get: { chosen.contains(gpu.slot) }, set: { if $0 { chosen.insert(gpu.slot) } else { chosen.remove(gpu.slot) } }))
                                .disabled(gpu.reason != nil && !chosen.contains(gpu.slot))
                            if let reason = gpu.reason { Text(reason).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                } else { ProgressView() }
            } footer: { Text("An isolated GPU is kept for virtual machines. Apps and the server itself cannot use it. At least one GPU must stay with the server. Applies after a restart.") }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            let found: Draft
            do {
                // Saving replaces the whole list, so it must not start from an empty one.
                original = Set(try await network.fetchDraft("system.advanced.config").strings("isolated_gpu_pci_ids"))
                chosen = original
                found = try await network.fetchDraft("system.advanced.get_gpu_pci_choices")
            } catch { problem = error.localizedDescription; return }
            choices = found.values.sorted { $0.key < $1.key }.compactMap { title, value in
                // 25.10 may give only the slot.
                if let slot = value.string { return (slot, title, nil) }
                guard let gpu = value.object, let slot = gpu["pci_slot"]?.string else { return nil }
                let isCritical = gpu["uses_system_critical_devices"]?.bool == true
                return (slot, title, isCritical ? gpu["critical_reason"]?.string ?? "The server needs a device beside it." : nil)
            }
        }
    }
}

struct SystemDatasetForm: View {
    @State private var pool = ""
    @State private var original: String?
    @State private var pools: [(value: String, title: String)] = []
    @State private var problem: String?
    var body: some View {
        ServerForm(title: "System Dataset", submitLabel: "Move", shownFields: ["pool"], canSubmit: original != nil && pool != original && !pool.isEmpty) {
            try await TrueNASNetworkManager.shared.sendFollowing("systemdataset.update", [["pool": pool]], title: "Move system dataset")
            Notices.shared.show("System dataset moved")
        } fields: { errors in
            Section {
                if let problem { Text(problem).foregroundStyle(.red) }
                else if original == nil { ProgressView() }
                else { ValidatedField(key: "pool", errors: errors) { NamePicker(title: "Pool", names: pools.map(\.value), name: $pool) } }
            } footer: { Text("Holds logs, reports and settings of SMB. SMB shares disconnect for a moment while it moves.") }
        }
        .task {
            pools = await TrueNASNetworkManager.shared.fetchChoices("systemdataset.pool_choices")
            do {
                pool = try await TrueNASNetworkManager.shared.fetchDraft("systemdataset.config").text("pool")
                original = pool
            } catch { problem = error.localizedDescription }
        }
    }
}

struct KMIPForm: View {
    @State private var draft = Draft()
    @State private var original: Draft?
    @State private var certificates: [(id: Int64, title: String)] = []
    @State private var authorities: [(id: Int64, title: String)] = []
    @State private var problem: String?

    var body: some View {
        let changes = original.map { draft.changes(from: $0) } ?? Draft()
        ServerForm(title: "Key Server (KMIP)", submitLabel: "Save", shownFields: ["server", "port", "certificate", "certificate_authority"], canSubmit: !changes.isEmpty, isLong: true) {
            try await TrueNASNetworkManager.shared.sendFollowing("kmip.update", [changes.any], title: "Change key server")
            Notices.shared.show("Settings saved")
        } fields: { errors in
            if let problem { Section { Text(problem).foregroundStyle(.red) } }
            else if original == nil { Section { ProgressView() } }
            else {
                Section {
                    Toggle("Use a key server", isOn: $draft.bool("enabled"))
                    TextSetting(title: "Server", key: "server", draft: $draft, errors: errors, prompt: "Required", emptyAsNull: true)
                    NumberSetting(title: "Port", key: "port", draft: $draft, errors: errors, prompt: "5696")
                    ReferencePicker(title: "Certificate", key: "certificate", draft: $draft, options: certificates, none: "None")
                    ReferencePicker(title: "Authority", key: "certificate_authority", draft: $draft, options: authorities, none: "None")
                }
                Section("Keys Kept There") {
                    Toggle("Self-encrypting disks", isOn: $draft.bool("manage_sed_disks"))
                    Toggle("Encrypted datasets", isOn: $draft.bool("manage_zfs_keys"))
                }
                Section {
                    Toggle("Test the connection first", isOn: Binding(get: { draft["validate"].bool ?? true }, set: { draft["validate"] = .bool($0) }))
                    if original?.bool("enabled") == true { Toggle("Move keys to a new server", isOn: $draft.bool("change_server")) }
                } footer: { Text("If the key server is lost while it holds the only copy of a key, so is the data. Export the keys first.").foregroundStyle(.orange) }
            }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            do { draft = try await network.fetchDraft("kmip.config"); original = draft } catch { problem = error.localizedDescription }
            guard let found = await optional("the certificates", { try await network.call(method: "certificate.query", as: [Draft].self) }) else { return }
            certificates = found.compactMap { entry in entry["id"].int.map { ($0, entry.text("name")) } }
            authorities = certificates
        }
    }
}
