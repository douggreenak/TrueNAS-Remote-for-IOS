import SwiftUI
import UniformTypeIdentifiers

extension ObjectType {
    static let kerberosRealm = ObjectType(
        service: "kerberos.realm", name: "Realm", plural: "Kerberos Realms", icon: "network",
        explanation: "Joining a domain adds its realm by itself.", shownFields: ["realm", "primary_kdc"],
        blank: Draft(["realm": .string(""), "primary_kdc": .null, "kdc": .array([]), "admin_server": .array([]), "kpasswd_server": .array([])]),
        title: { $0.text("realm") },
        detail: { $0.strings("kdc").isEmpty ? "Servers found by DNS" : $0.strings("kdc").joined(separator: ", ") },
        isValid: { !$0.text("realm").isEmpty },
        deletionEffects: { _ in ["Services that sign in through the realm stop working."] })

    static let kerberosKeytab = ObjectType(
        service: "kerberos.keytab", name: "Keytab", plural: "Kerberos Keytabs", icon: "key",
        explanation: "Files that let the server prove who it is.", shownFields: ["name", "file"],
        blank: Draft(["name": .string(""), "file": .null]),
        title: { $0.text("name") },
        isValid: { !$0.text("name").isEmpty && ($0.has("id") || $0["file"].string != nil) },
        deletionEffects: { _ in ["Services that sign in with it stop working."] })
}

private struct RealmFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    var body: some View {
        Section {
            TextSetting(title: "Realm", key: "realm", draft: $draft, errors: errors, prompt: "EXAMPLE.COM")
            TextSetting(title: "Primary server", key: "primary_kdc", draft: $draft, errors: errors, prompt: "Automatic", emptyAsNull: true)
        }
        StringListSection(title: "Servers (KDC)", prompt: "Name or address", footer: "With none, the server finds them by DNS.", items: $draft.strings("kdc"))
        StringListSection(title: "Admin Servers", prompt: "Name or address", items: $draft.strings("admin_server"))
        StringListSection(title: "Password Servers", prompt: "Name or address", items: $draft.strings("kpasswd_server"))
    }
}

private struct KeytabFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var isChoosing = false
    @State private var chosen: String?
    @State private var problem: String?

    var body: some View {
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            ValidatedField(key: "file", errors: errors) {
                Button(chosen ?? "Choose File", systemImage: "doc") { isChoosing = true }
                    .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.data]) { result in
                        do {
                            let url = try result.get()
                            let isScoped = url.startAccessingSecurityScopedResource()
                            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                            draft["file"] = .string(try Data(contentsOf: url).base64EncodedString())
                            chosen = url.lastPathComponent
                            problem = nil
                        } catch { problem = error.localizedDescription }
                    }
            }
        } footer: { if let problem { Text(problem).foregroundStyle(.red) } }
    }
}

/// The directory service: its state, and what can be done with it.
struct DirectoryServicesView: View {
    let lockout: LockoutGuard
    @State private var config = Draft()
    @State private var status = Draft()
    @State private var failures = LoadFailures()
    @State private var isLoaded = false
    @State private var sheet: Sheet?
    @State private var pending: PendingAction?
    @State private var problem: String?

    private enum Sheet: Int, Identifiable { case join, options, leave, kerberos; var id: Int { rawValue } }

    private var type: DirectoryType? { config["service_type"].string.flatMap(DirectoryType.init) }
    private var isOn: Bool { config.bool("enable") }

    var body: some View {
        ListState(isEmpty: !isLoaded, failures: failures, sections: ["directory services"],
                  empty: EmptyText("No Directory Service", icon: "person.2.badge.gearshape", detail: ""), refresh: load) {
            List {
                if let type {
                    configured(type)
                } else {
                    Section {
                        Button("Join a Directory", systemImage: "person.2.badge.plus") { sheet = .join }.requires("directoryservices.update")
                    } footer: { Text("Lets people sign in with accounts from Active Directory, FreeIPA or LDAP.") }
                }
                Section("Kerberos") {
                    NavigationLink("Realms") { ObjectPage(type: .kerberosRealm) { RealmFields(draft: $0, errors: $1) } }
                    NavigationLink("Keytabs") { ObjectPage(type: .kerberosKeytab) { KeytabFields(draft: $0, errors: $1) } }
                    Button("Kerberos Settings") { sheet = .kerberos }.requires("kerberos.update")
                }
            }
            .tightTop()
        }
        .confirmation($pending)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .join:     DirectoryJoinForm(config: config, saved: load)
            case .options:  DirectoryOptionsForm(config: config, saved: load)
            case .leave:    DirectoryLeaveForm(domain: domain, saved: load)
            case .kerberos:
                ConfigForm(title: "Kerberos Settings", service: "kerberos", shownFields: []) { $draft, _ in
                    Section("appdefaults") { TextField("None", text: $draft.text("appdefaults_aux"), axis: .vertical).font(.callout.monospaced()) }
                    Section("libdefaults") { TextField("None", text: $draft.text("libdefaults_aux"), axis: .vertical).font(.callout.monospaced()) }
                }
            }
        }
        .errorAlert($problem)
        .task { await load() }
    }

    private var domain: String {
        let configuration = Draft(config["configuration"].object ?? [:])
        return configuration["domain"].string ?? configuration.text("basedn")
    }

    @ViewBuilder private func configured(_ type: DirectoryType) -> some View {
        let state = isOn ? status.text("status") : "DISABLED"
        Section {
            LabeledContent("Service", value: type.title)
            LabeledContent("Domain", value: domain)
            LabeledContent("Status") {
                InlineLabel(["HEALTHY": "Working", "FAULTED": "Not working", "JOINING": "Joining", "LEAVING": "Leaving", "DISABLED": "Off"][state] ?? "Unknown",
                      systemImage: state == "HEALTHY" ? "checkmark.circle.fill" : state == "FAULTED" ? "exclamationmark.triangle.fill" : "circle")
                    .foregroundStyle(state == "HEALTHY" ? .green : state == "FAULTED" ? .red : .secondary)
            }
            if let message = status["status_msg"].string, isOn { Text(message).font(.callout).foregroundStyle(.secondary) }
        }
        Section {
            if isOn {
                Button("Settings", systemImage: "gearshape") { sheet = .options }.requires("directoryservices.update")
                Button("Reload Users and Groups", systemImage: "arrow.clockwise") {
                    run("directoryservices.cache_refresh", [], title: "Reload users and groups")
                }
                .requires("directoryservices.cache_refresh")
                Button("Clear ID Mappings", systemImage: "eraser") {
                    pending = PendingAction(title: "Clear ID Mappings", target: domain,
                                            effects: ["The server looks up every account again. This can be slow for a while."], button: "Clear") {
                        run("idmap.clear_idmap_cache", [], title: "Clear ID mappings")
                    }
                }
                .requires("idmap.clear_idmap_cache")
                Button("Turn Off", systemImage: "pause") { confirmOff() }.requires("directoryservices.update")
                if type != .ldap {
                    DestructiveRow("Leave Domain", systemImage: "rectangle.portrait.and.arrow.right") {
                        if let refusal { problem = refusal } else { sheet = .leave }
                    }
                    .requires("directoryservices.leave")
                }
            } else {
                Button("Turn On", systemImage: "play") { run("directoryservices.update", [["enable": true]], title: "Turn on \(type.title)") }
                    .requires("directoryservices.update")
                Button("Edit", systemImage: "pencil") { sheet = .join }.requires("directoryservices.update")
                DestructiveRow("Remove Settings", systemImage: "trash") {
                    pending = PendingAction(title: "Remove Settings", target: domain,
                                            effects: ["The server forgets how to connect to \(domain).", type == .ldap ? "Nothing changes in the directory." : "The server\u{2019}s account stays in the domain. To remove it, turn the service on and leave the domain instead."],
                                            button: "Remove") {
                        run("directoryservices.update", [["service_type": NSNull(), "enable": false, "credential": NSNull(), "configuration": NSNull()] as [String: Any]], title: "Remove directory settings")
                    }
                }
                .requires("directoryservices.update")
            }
        }
    }

    /// An account that is not one of the server's own comes from the directory.
    private var refusal: String? {
        guard !lockout.username.isEmpty, !lockout.users.isEmpty,
              !lockout.users.contains(where: { $0.username == lockout.username && $0.settings["local"].bool ?? true }) else { return nil }
        return "You are signed in as \(lockout.username), an account from this directory. Sign in with one of the server\u{2019}s own accounts first."
    }

    private func confirmOff() {
        if let refusal { problem = refusal; return }
        pending = PendingAction(title: "Turn Off", target: domain,
                                effects: ["People with accounts from \(domain) can no longer sign in or use shares.", "The settings are kept."], button: "Turn Off") {
            run("directoryservices.update", [["enable": false]], title: "Turn off directory service")
        }
    }

    private func run(_ method: String, _ params: [Any], title: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: params) else { return }
        Task {
            do { try await TrueNASNetworkManager.shared.runJob(method, data, title: title); Notices.shared.show("Done") }
            catch { problem = error.localizedDescription }
            await load()
        }
    }

    private func load() async {
        let network = TrueNASNetworkManager.shared
        async let c = attempt { try await network.fetchDraft("directoryservices.config") }
        async let s = attempt { try await network.fetchDraft("directoryservices.status") }
        if let value = failures.value("directory services", await c) { config = value; isLoaded = true }
        if case .success(let value) = await s { status = value }
    }
}

extension TrueNASNetworkManager {
    /// Starts a job and waits for it. Throws what went wrong.
    nonisolated func runJob(_ method: String, _ params: Data, title: String) async throws {
        let id = try await call(method: method, params: params, as: Int.self)
        try await JobCenter.shared.follow(id, title: title)
    }

    /// For methods that are jobs on some versions: waits if the answer is a job's number.
    @MainActor func sendFollowing(_ method: String, _ params: [Any], title: String) async throws {
        let answer = try await call(method: method, params: JSONSerialization.data(withJSONObject: params))
        if let id = try? JSONDecoder().decode(Int.self, from: answer) { try await JobCenter.shared.follow(id, title: title) }
    }
}

enum DirectoryType: String, CaseIterable {
    case activeDirectory = "ACTIVEDIRECTORY", ipa = "IPA", ldap = "LDAP"
    var title: String { self == .activeDirectory ? "Active Directory" : self == .ipa ? "FreeIPA" : "LDAP" }
}

// MARK: - Forms

/// What the join form holds, and what it sends.
struct DirectoryJoin {
    var type = DirectoryType.activeDirectory
    var configuration = Draft()
    /// NONE keeps the credential the server already has.
    var credentialType = "KERBEROS_USER"
    var username = ""
    var password = ""
    var certificate = ""
    let hasSavedCredential: Bool

    init(config: Draft) {
        hasSavedCredential = config["credential"].object != nil
        if let old = config["service_type"].string.flatMap(DirectoryType.init) {
            type = old
            configuration = Draft(config["configuration"].object ?? [:])
            if hasSavedCredential { credentialType = "NONE" }
        } else { reset(to: .activeDirectory) }
    }

    mutating func reset(to new: DirectoryType) {
        type = new
        let hostname = configuration["hostname"]
        switch new {
        case .activeDirectory:
            configuration = Draft(["service_type": .string("ACTIVEDIRECTORY"), "domain": .string(""), "hostname": hostname, "computer_account_ou": .null, "site": .null])
            credentialType = "KERBEROS_USER"
        case .ipa:
            configuration = Draft(["service_type": .string("IPA"), "domain": .string(""), "hostname": hostname, "target_server": .string(""), "basedn": .string(""),
                                   "validate_certificates": .bool(true)])
            credentialType = "KERBEROS_USER"
        case .ldap:
            configuration = Draft(["service_type": .string("LDAP"), "server_urls": .array([]), "basedn": .string(""), "starttls": .bool(false),
                                   "validate_certificates": .bool(true), "schema": .string("RFC2307")])
            credentialType = "LDAP_PLAIN"
        }
    }

    var isComplete: Bool {
        let needed: [String] = switch type {
        case .activeDirectory: ["domain", "hostname"]
        case .ipa: ["domain", "hostname", "target_server", "basedn"]
        case .ldap: ["basedn"]
        }
        guard needed.allSatisfy({ !configuration.text($0).isEmpty }), type != .ldap || !configuration.strings("server_urls").isEmpty else { return false }
        return switch credentialType {
        case "KERBEROS_USER", "LDAP_PLAIN": !username.isEmpty && !password.isEmpty
        case "LDAP_MTLS": !certificate.isEmpty
        default: true
        }
    }

    var update: Draft {
        var update = Draft(["service_type": .string(type.rawValue), "enable": .bool(true), "configuration": .object(configuration.values)])
        var credential: [String: JSONValue] = ["credential_type": .string(credentialType)]
        switch credentialType {
        case "KERBEROS_USER": credential["username"] = .string(username); credential["password"] = .string(password)
        case "LDAP_PLAIN":    credential["binddn"] = .string(username); credential["bindpw"] = .string(password)
        case "LDAP_MTLS":     credential["client_certificate"] = .string(certificate)
        case "NONE":          return update
        default: break
        }
        update["credential"] = .object(credential)
        return update
    }
}

private struct DirectoryJoinForm: View {
    let saved: () async -> Void
    private let isNew: Bool
    @State private var join: DirectoryJoin
    @State private var certificates: [String] = []

    init(config: Draft, saved: @escaping () async -> Void) {
        self.saved = saved
        isNew = config["service_type"].string == nil
        _join = State(initialValue: DirectoryJoin(config: config))
    }

    var body: some View {
        ServerForm(title: isNew ? "Join a Directory" : "Edit Directory", submitLabel: join.type == .ldap ? "Connect" : "Join", shownFields: [],
                   canSubmit: join.isComplete, isLong: true) {
            let params = try JSONSerialization.data(withJSONObject: [join.update.any])
            do { try await TrueNASNetworkManager.shared.runJob("directoryservices.update", params, title: "Join \(join.type.title)") }
            catch { await saved(); throw error }
            Notices.shared.show("Connected to \(join.type.title)")
            await saved()
        } fields: { errors in
            if isNew {
                Section {
                    Picker("Service", selection: Binding(get: { join.type }, set: { join.reset(to: $0) })) {
                        ForEach(DirectoryType.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
            switch join.type {
            case .activeDirectory:
                Section {
                    TextSetting(title: "Domain", key: "domain", draft: $join.configuration, errors: errors, prompt: "example.com")
                    TextSetting(title: "This server\u{2019}s name", key: "hostname", draft: $join.configuration, errors: errors, prompt: "Required")
                } footer: { Text("The server must use the domain\u{2019}s DNS, and its clock must be right.") }
                account
                Section("Advanced") {
                    TextSetting(title: "Computer OU", key: "computer_account_ou", draft: $join.configuration, errors: errors, prompt: "Default", emptyAsNull: true)
                    TextSetting(title: "Site", key: "site", draft: $join.configuration, errors: errors, prompt: "Automatic", emptyAsNull: true)
                    Toggle("Usernames without the domain", isOn: $join.configuration.bool("use_default_domain"))
                    Toggle("Trusted domains", isOn: $join.configuration.bool("enable_trusted_domains"))
                }
            case .ipa:
                Section {
                    TextSetting(title: "IPA server", key: "target_server", draft: $join.configuration, errors: errors, prompt: "ipa.example.com")
                    TextSetting(title: "Domain", key: "domain", draft: $join.configuration, errors: errors, prompt: "example.com")
                    TextSetting(title: "Base DN", key: "basedn", draft: $join.configuration, errors: errors, prompt: "dc=example,dc=com")
                    TextSetting(title: "This server\u{2019}s name", key: "hostname", draft: $join.configuration, errors: errors, prompt: "Required")
                }
                account
                Section { Toggle("Check certificates", isOn: $join.configuration.bool("validate_certificates")) }
            case .ldap:
                StringListSection(title: "Servers", prompt: "ldaps://ldap.example.com", items: $join.configuration.strings("server_urls"))
                Section { TextSetting(title: "Base DN", key: "basedn", draft: $join.configuration, errors: errors, prompt: "dc=example,dc=com") }
                account
                Section {
                    Toggle("StartTLS", isOn: $join.configuration.bool("starttls"))
                    Toggle("Check certificates", isOn: $join.configuration.bool("validate_certificates"))
                    Picker("Schema", selection: $join.configuration.text("schema")) { Text("RFC 2307").tag("RFC2307"); Text("RFC 2307bis").tag("RFC2307BIS") }
                }
            }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            certificates = (await optional("the certificates") { try await network.fetchDraft("directoryservices.certificate_choices") })?.values.keys.sorted() ?? []
            if join.configuration["hostname"].string == nil, join.type != .ldap,
               let name = await optional("the server's name", { try await network.fetchDraft("network.configuration.config")["hostname"] }) { join.configuration["hostname"] = name }
        }
    }

    private var account: some View {
        Section {
            if join.type == .ldap || join.hasSavedCredential {
                Picker("Sign in with", selection: $join.credentialType) {
                    if join.hasSavedCredential { Text("What is saved").tag("NONE") }
                    if join.type == .ldap {
                        Text("Name and password").tag("LDAP_PLAIN")
                        Text("Certificate").tag("LDAP_MTLS")
                        Text("Nothing").tag("LDAP_ANONYMOUS")
                    } else { Text("Administrator").tag("KERBEROS_USER") }
                }
            }
            if ["KERBEROS_USER", "LDAP_PLAIN"].contains(join.credentialType) {
                TextField(join.type == .ldap ? "Bind DN" : "Administrator", text: $join.username).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .accessibilityIdentifier("directoryUser")
                SecretField("Password", text: $join.password).accessibilityIdentifier("directoryPassword")
            }
            if join.credentialType == "LDAP_MTLS" {
                Picker("Certificate", selection: $join.certificate) {
                    if join.certificate.isEmpty { Text("Choose").tag("") }
                    ForEach(certificates, id: \.self) { Text($0).tag($0) }
                }
            }
        } header: { Text("Account") } footer: {
            if join.credentialType == "KERBEROS_USER" { Text("An account that may add computers to the domain. It is used once and not kept.") }
        }
    }
}

/// The settings that may change while the service is on.
private struct DirectoryOptionsForm: View {
    let config: Draft
    let saved: () async -> Void
    @State private var draft: Draft

    init(config: Draft, saved: @escaping () async -> Void) {
        self.config = config
        self.saved = saved
        _draft = State(initialValue: config)
    }

    var body: some View {
        ServerForm(title: "Directory Settings", submitLabel: "Save", shownFields: [], canSubmit: !draft.changes(from: config).isEmpty) {
            let params = try JSONSerialization.data(withJSONObject: [draft.changes(from: config).any])
            try await TrueNASNetworkManager.shared.runJob("directoryservices.update", params, title: "Change directory settings")
            Notices.shared.show("Settings saved")
            await saved()
        } fields: { errors in
            Section {
                Toggle("Offer its users in lists", isOn: $draft.bool("enable_account_cache"))
                Toggle("Keep DNS up to date", isOn: $draft.bool("enable_dns_updates"))
                NumberSetting(title: "Timeout (seconds)", key: "timeout", draft: $draft, errors: errors, prompt: "10")
            } footer: { Text("Turn the service off to change anything else.") }
        }
    }
}

private struct DirectoryLeaveForm: View {
    let domain: String
    let saved: () async -> Void
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        ServerForm(title: "Leave Domain", submitLabel: "Leave", shownFields: [], canSubmit: !username.isEmpty && !password.isEmpty) {
            let credential = ["credential_type": "KERBEROS_USER", "username": username, "password": password]
            let params = try JSONSerialization.data(withJSONObject: [["credential": credential]])
            do { try await TrueNASNetworkManager.shared.runJob("directoryservices.leave", params, title: "Leave \(domain)") }
            catch { await saved(); throw error }
            Notices.shared.show("Left \(domain)")
            await saved()
        } fields: { _ in
            Section {
                Text("People with accounts from \(domain) can no longer sign in or use shares. The server\u{2019}s account is removed from the domain.").foregroundStyle(.orange)
            }
            Section {
                TextField("Administrator", text: $username).autocorrectionDisabled().textInputAutocapitalization(.never)
                SecretField("Password", text: $password)
            } footer: { Text("An account that may remove computers from the domain. It is not kept.") }
        }
    }
}
