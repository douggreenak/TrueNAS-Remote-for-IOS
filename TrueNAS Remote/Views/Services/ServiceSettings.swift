import SwiftUI

/// The settings form of a service, whichever it is.
struct ServiceSettingsForm: View {
    let service: SystemService
    static let known: Set = ["cifs", "nfs", "iscsitarget", "nvmet", "s3", "webshare", "ftp", "ssh", "snmp", "ups"]

    var body: some View {
        switch service.name {
        case "cifs":        SMBServiceForm()
        case "nfs":         NFSServiceForm()
        case "iscsitarget": ISCSIServiceForm()
        case "nvmet":       NVMeServiceForm()
        case "s3":          S3ServiceForm()
        case "webshare":    WebShareServiceForm()
        case "ftp":         FTPServiceForm()
        case "ssh":         SSHServiceForm()
        case "snmp":        SNMPServiceForm()
        case "ups":         UPSServiceForm()
        default:            ContentUnavailableView("No Settings", systemImage: "gearshape")
        }
    }
}

struct SSHServiceForm: View {
    @State private var interfaces: [(value: String, title: String)] = []
    @State private var groups: [String] = []
    private static let logLevels = ["", "QUIET", "FATAL", "ERROR", "INFO", "VERBOSE", "DEBUG", "DEBUG2", "DEBUG3"]
    private static let facilities = ["", "DAEMON", "USER", "AUTH"] + (0...7).map { "LOCAL\($0)" }

    var body: some View {
        ConfigForm(title: "SSH Settings", service: "ssh", shownFields: ["tcpport", "password_login_groups", "bindiface", "options"]) { $draft, errors in
            Section {
                NumberSetting(title: "Port", key: "tcpport", draft: $draft, errors: errors, prompt: "22")
                Toggle("Allow signing in with a password", isOn: $draft.bool("passwordauth"))
                Toggle("Allow Kerberos", isOn: $draft.bool("kerberosauth"))
                Toggle("Allow port forwarding", isOn: $draft.bool("tcpfwd"))
                Toggle("Compress", isOn: $draft.bool("compression"))
            } footer: { if draft.bool("passwordauth") { Text("SSH keys are safer than passwords, which can be guessed.") } }
            if draft.bool("passwordauth") {
                Section {
                    ChoiceToggles(choices: groups.map { ($0, $0) }, chosen: $draft.strings("password_login_groups"))
                FieldErrorTexts(key: "password_login_groups", errors: errors)
                } header: { Text("Groups That May Use a Password") } footer: { Text("Users can also be allowed one by one, in their own settings.") }
            }
            Section {
                ChoiceToggles(choices: interfaces, chosen: $draft.strings("bindiface"))
                FieldErrorTexts(key: "bindiface", errors: errors)
            } header: { Text("Listen on") } footer: { if draft.strings("bindiface").isEmpty { Text("Every interface.") } }
            Section("Logs and Old Clients") {
                Picker("SFTP log level", selection: $draft.text("sftp_log_level")) { ForEach(Self.logLevels, id: \.self) { Text($0.isEmpty ? "Default" : $0.capitalized).tag($0) } }
                Picker("SFTP log facility", selection: $draft.text("sftp_log_facility")) { ForEach(Self.facilities, id: \.self) { Text($0.isEmpty ? "Default" : $0.capitalized).tag($0) } }
                ChoiceToggles(choices: [("AES128-CBC", "Allow AES128-CBC (weak)"), ("NONE", "Allow no encryption")], chosen: $draft.strings("weak_ciphers"))
            }
            OptionsSection(key: "options", draft: $draft, errors: errors)
        }
        .task {
            interfaces = await TrueNASNetworkManager.shared.fetchChoices("ssh.bindiface_choices")
            // Built-in groups are for the system's own accounts, except those for administrators.
            groups = ((await optional("the groups") { try await TrueNASNetworkManager.shared.fetchGroups() }) ?? []).filter { !$0.builtIn || $0.name.contains("administrators") }.map(\.name)
        }
    }
}

/// Lines added to a service's configuration file as they are.
private struct OptionsSection: View {
    var title = "More Options"
    let key: String
    @Binding var draft: Draft
    let errors: FormErrors
    var body: some View {
        Section {
            ValidatedField(key: key, errors: errors) {
                TextField("None", text: $draft.text(key), axis: .vertical).font(.body.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never)
            }
        } header: { Text(title) } footer: { Text("Added to the configuration file as they are. A mistake can keep the service from starting.") }
    }
}

struct FTPServiceForm: View {
    @State private var certificates: [(id: Int64, title: String)] = []
    private static let policies = [("on", "Everything"), ("off", "Nothing"), ("data", "Only files"), ("!data", "All but files"), ("auth", "Only signing in"), ("ctrl", "Only commands"),
                                   ("ctrl+data", "Commands and files"), ("ctrl+!data", "Commands, not files"), ("auth+data", "Signing in and files"), ("auth+!data", "Signing in, not files")]
    private static let tls = [("tls_opt_no_session_reuse_required", "Do not require session reuse"), ("tls_opt_allow_client_renegotiations", "Allow renegotiation"), ("tls_opt_allow_dot_login", "Allow .tlslogin files"),
                              ("tls_opt_allow_per_user", "Allow settings per user"), ("tls_opt_common_name_required", "Require a common name"), ("tls_opt_dns_name_required", "Require a DNS name"),
                              ("tls_opt_ip_address_required", "Require an IP address"), ("tls_opt_enable_diags", "Write diagnostics"), ("tls_opt_export_cert_data", "Export certificate data"),
                              ("tls_opt_no_empty_fragments", "No empty fragments"), ("tls_opt_stdenvvars", "Set environment variables")]

    var body: some View {
        ConfigForm(title: "FTP Settings", service: "ftp", shownFields: ["port", "clients", "ipconnections", "loginattempt", "timeout", "timeout_notransfer", "anonpath", "banner", "filemask", "dirmask", "masqaddress",
                                                                        "passiveportsmin", "passiveportsmax", "localuserbw", "localuserdlbw", "anonuserbw", "anonuserdlbw", "ssltls_certificate", "options"]) { $draft, errors in
            Section {
                NumberSetting(title: "Port", key: "port", draft: $draft, errors: errors, prompt: "21")
                NumberSetting(title: "Clients at once", key: "clients", draft: $draft, errors: errors)
                NumberSetting(title: "Connections per address", key: "ipconnections", draft: $draft, errors: errors, prompt: "0")
                NumberSetting(title: "Sign-in attempts", key: "loginattempt", draft: $draft, errors: errors)
                NumberSetting(title: "Idle seconds", key: "timeout", draft: $draft, errors: errors)
                NumberSetting(title: "Seconds without a transfer", key: "timeout_notransfer", draft: $draft, errors: errors)
            } footer: { Text("0 means no limit.") }
            Section {
                Toggle("Encrypt with TLS", isOn: $draft.bool("tls"))
                if draft.bool("tls") {
                    ValidatedField(key: "ssltls_certificate", errors: errors) { ReferencePicker(title: "Certificate", key: "ssltls_certificate", draft: $draft, options: certificates, none: "None") }
                    Picker("Must be encrypted", selection: $draft.text("tls_policy")) { ForEach(Self.policies, id: \.0) { Text($0.1).tag($0.0) } }
                }
            } footer: { if !draft.bool("tls") { Text("Passwords and files cross the network where anyone can read them.").foregroundStyle(.orange) } }
            Section("Who May Sign In") {
                Toggle("Local users", isOn: $draft.bool("onlylocal"))
                Toggle("Anyone, without a password", isOn: $draft.bool("onlyanonymous"))
                if draft.bool("onlyanonymous") {
                    ValidatedField(key: "anonpath", errors: errors) { FolderField(title: "Their folder", path: Binding(get: { draft.text("anonpath") }, set: { draft["anonpath"] = $0.isEmpty ? .null : .string($0) })) }
                }
                Toggle("Keep users in their home folder", isOn: $draft.bool("defaultroot"))
                Toggle("Continue interrupted transfers", isOn: $draft.bool("resume"))
                Toggle("Transfers between two servers (FXP)", isOn: $draft.bool("fxp"))
                Toggle("Check user names (ident)", isOn: $draft.bool("ident"))
                Toggle("Look up names of clients", isOn: $draft.bool("reversedns"))
            }
            Section {
                TextSetting(title: "File permissions mask", key: "filemask", draft: $draft, errors: errors, prompt: "077")
                TextSetting(title: "Folder permissions mask", key: "dirmask", draft: $draft, errors: errors, prompt: "022")
            } footer: { Text("Permissions that new files and folders do not get.") }
            Section("Passive Mode") {
                TextSetting(title: "Public address", key: "masqaddress", draft: $draft, errors: errors)
                NumberSetting(title: "First port", key: "passiveportsmin", draft: $draft, errors: errors, prompt: "Any")
                NumberSetting(title: "Last port", key: "passiveportsmax", draft: $draft, errors: errors, prompt: "Any")
            }
            Section {
                NumberSetting(title: "Local uploads", key: "localuserbw", draft: $draft, errors: errors)
                NumberSetting(title: "Local downloads", key: "localuserdlbw", draft: $draft, errors: errors)
                NumberSetting(title: "Anonymous uploads", key: "anonuserbw", draft: $draft, errors: errors)
                NumberSetting(title: "Anonymous downloads", key: "anonuserdlbw", draft: $draft, errors: errors)
            } header: { Text("Speed Limits") } footer: { Text("In KiB per second. 0 means no limit.") }
            Section("Greeting") { ValidatedField(key: "banner", errors: errors) { TextField("Automatic", text: $draft.text("banner"), axis: .vertical) } }
            if draft.bool("tls") { Section("TLS Details") { ForEach(Self.tls, id: \.0) { key, title in Toggle(title, isOn: $draft.bool(key)) } } }
            OptionsSection(key: "options", draft: $draft, errors: errors)
        }
        .task {
            guard let found = await optional("the certificates", { try await TrueNASNetworkManager.shared.fetchCertificates() }) else { return }
            certificates = found.map { (Int64($0.id), $0.name) }
        }
    }
}

struct SNMPServiceForm: View {
    var body: some View {
        ConfigForm(title: "SNMP Settings", service: "snmp", shownFields: ["location", "contact", "community", "v3_username", "v3_password", "v3_privpassphrase", "options"]) { $draft, errors in
            Section {
                TextSetting(title: "Location", key: "location", draft: $draft, errors: errors)
                TextSetting(title: "Contact", key: "contact", draft: $draft, errors: errors, prompt: "name@example.com")
                TextSetting(title: "Community", key: "community", draft: $draft, errors: errors, prompt: "public")
                Toggle("Send traps", isOn: $draft.bool("traps"))
                Toggle("Report ZIL statistics", isOn: $draft.bool("zilstat"))
            } footer: { Text("The community works like a password, but crosses the network unencrypted.") }
            Section {
                Toggle("SNMP version 3", isOn: $draft.bool("v3"))
                if draft.bool("v3") {
                    TextSetting(title: "User", key: "v3_username", draft: $draft, errors: errors, prompt: "Required")
                    Picker("Sign-in", selection: $draft.text("v3_authtype")) { Text("None").tag(""); Text("MD5").tag("MD5"); Text("SHA").tag("SHA") }
                    ValidatedField(key: "v3_password", errors: errors) { SecretField("Password, 8 or more characters", text: $draft.text("v3_password")) }
                    Picker("Encryption", selection: $draft.text("v3_privproto", emptyAsNull: true)) { Text("None").tag(""); Text("AES").tag("AES"); Text("DES").tag("DES") }
                    if !draft.text("v3_privproto").isEmpty {
                        ValidatedField(key: "v3_privpassphrase", errors: errors) { SecretField("Encryption passphrase", text: $draft.text("v3_privpassphrase", emptyAsNull: true)) }
                    }
                }
            }
            Section {
                Picker("Log", selection: Binding(get: { draft["loglevel"].int ?? 3 }, set: { draft["loglevel"] = .int($0) })) {
                    ForEach(SyslogForm.levels.indices, id: \.self) { Text(SyslogForm.levels[$0].1).tag(Int64($0)) }
                }
            }
            OptionsSection(key: "options", draft: $draft, errors: errors)
        }
    }
}

struct UPSServiceForm: View {
    @State private var ports: [String] = []
    @State private var drivers: [(value: String, title: String)] = []

    var body: some View {
        ConfigForm(title: "UPS Settings", service: "ups", shownFields: ["identifier", "driver", "port", "remotehost", "remoteport", "monuser", "monpwd", "shutdowntimer", "shutdowncmd", "nocommwarntime", "hostsync", "extrausers", "options", "optionsupsd"]) { $draft, errors in
            Section {
                TextSetting(title: "Name", key: "identifier", draft: $draft, errors: errors, prompt: "ups")
                TextSetting(title: "Description", key: "description", draft: $draft, errors: errors)
                Picker("Connected to", selection: $draft.text("mode")) { Text("This server").tag("MASTER"); Text("Another server").tag("SLAVE") }
                if draft.text("mode") == "SLAVE" {
                    TextSetting(title: "Host", key: "remotehost", draft: $draft, errors: errors, prompt: "Required")
                    NumberSetting(title: "Port", key: "remoteport", draft: $draft, errors: errors, prompt: "3493")
                } else {
                    ValidatedField(key: "driver", errors: errors) {
                        Picker("Driver", selection: $draft.text("driver")) {
                            if draft.text("driver").isEmpty { Text("Choose").tag("") }
                            else if !drivers.contains(where: { $0.value == draft.text("driver") }) { Text(draft.text("driver")).tag(draft.text("driver")) }
                            ForEach(drivers, id: \.value) { Text($0.title).tag($0.value) }
                        }
                        .pickerStyle(.navigationLink)
                    }
                    ValidatedField(key: "port", errors: errors) { NamePicker(title: "Port", names: ports, name: $draft.text("port")) }
                }
            }
            Section {
                Picker("Shut down", selection: $draft.text("shutdown")) { Text("When the battery is low").tag("LOWBATT"); Text("After some time on battery").tag("BATT") }
                if draft.text("shutdown") == "BATT" { NumberSetting(title: "Seconds on battery", key: "shutdowntimer", draft: $draft, errors: errors, prompt: "30") }
                Toggle("Turn the UPS off as well", isOn: $draft.bool("powerdown"))
                TextSetting(title: "Command", key: "shutdowncmd", draft: $draft, errors: errors, prompt: "Default", emptyAsNull: true)
            } header: { Text("When the Power Fails") } footer: { if draft.bool("powerdown") { Text("Everything else on the UPS loses power too.").foregroundStyle(.orange) } }
            Section {
                TextSetting(title: "User", key: "monuser", draft: $draft, errors: errors, prompt: "Required")
                ValidatedField(key: "monpwd", errors: errors) { LabeledContent("Password") { SecretField("Required", text: $draft.text("monpwd")).multilineTextAlignment(.trailing) } }
                Toggle("Let other servers connect", isOn: $draft.bool("rmonitor"))
                NumberSetting(title: "Warn after seconds without contact", key: "nocommwarntime", draft: $draft, errors: errors, prompt: "300")
                NumberSetting(title: "Seconds to wait for other servers", key: "hostsync", draft: $draft, errors: errors, prompt: "15")
            } header: { Text("Monitoring") } footer: { Text("Other servers on the same UPS sign in with this user.") }
            OptionsSection(title: "More Users (upsd.users)", key: "extrausers", draft: $draft, errors: errors)
            OptionsSection(title: "Options for the UPS (ups.conf)", key: "options", draft: $draft, errors: errors)
            OptionsSection(title: "Options for the Service (upsd.conf)", key: "optionsupsd", draft: $draft, errors: errors)
        }
        .task {
            ports = (await optional("the ports") { try await TrueNASNetworkManager.shared.call(method: "ups.port_choices", as: [String].self) }) ?? []
            drivers = await TrueNASNetworkManager.shared.fetchChoices("ups.driver_choices")
        }
    }
}
