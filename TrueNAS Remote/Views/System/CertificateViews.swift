import SwiftUI

/// What the app asks about a certificate or a signing request, as the server describes it.
extension Certificate {
    init(_ entry: Draft) {
        self.init(id: Int(entry["id"].int ?? -1), name: entry.text("name"), commonName: entry["common"].string ?? entry.text("name"),
                  issuer: entry["issuer"].string ?? "—", san: entry.strings("san"),
                  from: entry["from"].string.flatMap(Certificate.date), until: entry["until"].string.flatMap(Certificate.date),
                  keyType: entry["key_type"].string ?? "—", keyLength: Int(entry["key_length"].int ?? 0))
    }
}

struct CertificatesView: View {
    @State private var entries: [Draft] = []
    @State private var failures = LoadFailures()
    @State private var creating: CertificateKind?

    var body: some View {
        ListState(isEmpty: entries.isEmpty, failures: failures, sections: ["certificates"],
                  empty: EmptyText("No Certificates", icon: "lock.shield", detail: "No certificates installed."), refresh: load) {
            List {
                section("Certificates", entries.filter { !$0.bool("cert_type_CSR") })
                section("Signing Requests", entries.filter { $0.bool("cert_type_CSR") })
                Section {
                    NavigationLink { ObjectPage(type: .dnsAuthenticator) { DNSAuthenticatorFields(draft: $0, errors: $1) } } label: { Label("DNS Providers", systemImage: "network.badge.shield.half.filled") }
                } footer: { Text("Let's Encrypt and other ACME services check that you own a domain through its DNS provider.") }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Add Certificate", systemImage: "plus") {
                    Button("Import Certificate", systemImage: "square.and.arrow.down") { creating = .imported }
                    Button("New Signing Request", systemImage: "signature") { creating = .request }
                    Button("Import Signing Request", systemImage: "tray.and.arrow.down") { creating = .importedRequest }
                }
                .requires("certificate.create")
            }
        }
        .sheet(item: $creating) { CertificateForm(kind: $0, saved: load) }
        .task { await load() }
    }

    @ViewBuilder private func section(_ title: String, _ items: [Draft]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items, id: \.["id"].int) { entry in
                    NavigationLink { CertificateDetailView(entry: entry, changed: load) } label: { CertRow(cert: Certificate(entry), isRequest: entry.bool("cert_type_CSR")) }
                }
            }
        }
    }

    private func load() async {
        let result = await attempt { try await TrueNASNetworkManager.shared.call(method: "certificate.query", as: [Draft].self) }
        if let value = failures.value("certificates", result) { entries = value }
    }
}

private struct CertRow: View {
    let cert: Certificate
    let isRequest: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isRequest ? "signature" : "lock.shield.fill").foregroundStyle(isRequest ? Color.secondary : cert.expiryColor).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(cert.name).font(.body.weight(.medium))
                Text(cert.commonName).font(.caption).foregroundStyle(.secondary)
                if !isRequest, cert.issuer != "—" { Text(cert.issuer).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            if !isRequest {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(cert.expiryLabel).font(.caption.bold()).foregroundStyle(cert.expiryColor)
                    if let until = cert.until { Text(until, format: .dateTime.month(.abbreviated).day().year()).font(.caption2).foregroundStyle(.secondary) }
                }
            }
        }
    }
}

struct CertificateDetailView: View {
    @State var entry: Draft
    let changed: () async -> Void
    @State private var isEditing = false
    @State private var isOrdering = false
    @State private var pending: PendingAction?
    @State private var problem: String?
    @State private var file: URL?
    @Environment(\.dismiss) private var dismiss

    private var cert: Certificate { Certificate(entry) }
    private var isRequest: Bool { entry.bool("cert_type_CSR") }

    var body: some View {
        List {
            Section {
                LabeledContent("Common name", value: cert.commonName)
                if !isRequest {
                    LabeledContent("Issuer", value: cert.issuer)
                    LabeledContent("Expires") { Text(cert.until.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "Unknown").foregroundStyle(cert.expiryColor) }
                }
                if cert.keyLength > 0 { LabeledContent("Key", value: "\(cert.keyType), \(cert.keyLength) bits") }
                if !entry.text("digest_algorithm").isEmpty { LabeledContent("Signature", value: entry.text("digest_algorithm")) }
                if entry["acme"].object != nil, let days = entry["renew_days"].int { LabeledContent("Renews", value: "\(days) days before it expires") }
                if entry.bool("add_to_trusted_store") { LabeledContent("Trusted by this server", value: "Yes") }
            }
            if !cert.san.isEmpty { Section("Valid For") { ForEach(cert.san, id: \.self) { Text($0).font(.callout.monospaced()) } } }
            if !entry.text("fingerprint").isEmpty { Section("Fingerprint") { Text(entry.text("fingerprint")).font(.caption.monospaced()).textSelection(.enabled) } }
            Section {
                if isRequest {
                    Button("Get Certificate with ACME", systemImage: "checkmark.seal") { isOrdering = true }.requires("certificate.create")
                    export("Save Signing Request", "CSR", "csr")
                } else { export("Save Certificate", "certificate", "crt") }
                export("Save Private Key", "privatekey", "key")
            } footer: { if entry["privatekey"].string != nil { Text("Anyone with the private key can pretend to be this server.") } }
            Section { DestructiveRow(isRequest ? "Delete Signing Request" : "Delete Certificate", systemImage: "trash") { confirmDeletion() }.requires("certificate.delete") }
        }
        .tightTop()
        .navigationTitle(cert.name)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("Edit") { isEditing = true }.requires("certificate.update") } }
        .sheet(isPresented: $isEditing) { CertificateEditForm(entry: entry, saved: reload) }
        .background { Color.clear.sheet(isPresented: $isOrdering) { CertificateForm(kind: .acme(entry), saved: changed) } }
        .confirmation($pending)
        .savesFile($file)
        .errorAlert($problem)
    }

    @ViewBuilder private func export(_ title: String, _ key: String, _ suffix: String) -> some View {
        if let text = entry[key].string, text.contains("-----BEGIN") {
            Button(title, systemImage: "square.and.arrow.down") {
                do {
                    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let target = folder.appending(path: "\(cert.name).\(suffix)")
                    try Data(text.utf8).write(to: target, options: .completeFileProtection)
                    file = target
                } catch { problem = error.localizedDescription }
            }
        }
    }

    private func reload() async {
        await changed()
        let network = TrueNASNetworkManager.shared
        if let id = entry["id"].int, let new = try? await network.fetchDraft("certificate", id: Int(id)) { entry = new }
    }

    private func confirmDeletion() {
        let isACME = entry["acme"].object != nil
        pending = PendingAction(title: isRequest ? "Delete Signing Request" : "Delete Certificate", target: cert.name,
                                effects: ["Its private key is deleted too and cannot be recovered."] + (isACME ? ["The certificate is revoked, so copies elsewhere stop working."] : []), button: "Delete") {
            Task {
                do {
                    try await TrueNASNetworkManager.shared.sendFollowing("certificate.delete", [entry["id"].int ?? -1], title: "Delete \(cert.name)")
                    Notices.shared.show("\(cert.name) deleted")
                    await changed()
                    dismiss()
                } catch { problem = error.localizedDescription }
            }
        }
    }
}

private struct CertificateEditForm: View {
    let entry: Draft
    let saved: () async -> Void
    @State private var draft: Draft

    init(entry: Draft, saved: @escaping () async -> Void) {
        self.entry = entry
        self.saved = saved
        _draft = State(initialValue: entry)
    }

    var body: some View {
        let changes = draft.changes(from: entry)
        ServerForm(title: "Edit Certificate", submitLabel: "Save", shownFields: ["name", "renew_days", "add_to_trusted_store"], canSubmit: !changes.isEmpty && !draft.text("name").isEmpty) {
            try await TrueNASNetworkManager.shared.sendFollowing("certificate.update", [entry["id"].int ?? -1, changes.any], title: "Save certificate")
            Notices.shared.show("Changes saved")
            await saved()
        } fields: { errors in
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            if entry["acme"].object != nil { NumberSetting(title: "Renew days before expiry", key: "renew_days", draft: $draft, errors: errors, prompt: "10") }
            if !entry.bool("cert_type_CSR") {
                ValidatedField(key: "add_to_trusted_store", errors: errors) { Toggle("Trust it on this server", isOn: $draft.bool("add_to_trusted_store")) }
            }
        }
    }
}

enum CertificateKind: Identifiable {
    case imported, request, importedRequest
    /// Ordered with a signing request.
    case acme(Draft)

    var id: String { type }
    var type: String {
        switch self {
        case .imported:        "CERTIFICATE_CREATE_IMPORTED"
        case .request:         "CERTIFICATE_CREATE_CSR"
        case .importedRequest: "CERTIFICATE_CREATE_IMPORTED_CSR"
        case .acme:            "CERTIFICATE_CREATE_ACME"
        }
    }
    var title: String {
        switch self {
        case .imported:        "Import Certificate"
        case .request:         "New Signing Request"
        case .importedRequest: "Import Signing Request"
        case .acme:            "Get Certificate"
        }
    }

    var blank: Draft {
        var draft = Draft(["name": .string(""), "create_type": .string(type)])
        switch self {
        case .imported:        draft["certificate"] = .string(""); draft["privatekey"] = .null; draft["passphrase"] = .null; draft["add_to_trusted_store"] = .bool(false)
        case .importedRequest: draft["CSR"] = .string(""); draft["privatekey"] = .string(""); draft["passphrase"] = .null
        case .request:
            draft["key_type"] = .string("RSA"); draft["key_length"] = .int(2048); draft["ec_curve"] = .string("SECP384R1"); draft["digest_algorithm"] = .string("SHA256"); draft["san"] = .array([])
            for key in ["common", "country", "state", "city", "organization", "organizational_unit", "email"] { draft[key] = .null }
        case .acme:            draft["acme_directory_uri"] = .string("https://acme-v02.api.letsencrypt.org/directory"); draft["tos"] = .bool(false); draft["renew_days"] = .int(10); draft["dns_mapping"] = .object([:])
        }
        return draft
    }

    /// The names an ACME service will check, as the server lists them.
    static func domains(of request: Draft) -> [String] {
        var names = [request["common"].string].compactMap { $0 }.filter { !$0.isEmpty }
        for name in request.strings("san") where !names.contains(name) { names.append(name) }
        return names
    }

    func isComplete(_ draft: Draft) -> Bool {
        guard !draft.text("name").isEmpty else { return false }
        switch self {
        case .imported:        return !draft.text("certificate").isEmpty
        case .importedRequest: return !draft.text("CSR").isEmpty && !draft.text("privatekey").isEmpty
        case .request:         return !draft.strings("san").isEmpty
        case .acme(let request):
            let mapping = draft["dns_mapping"].object ?? [:]
            return draft.bool("tos") && !draft.text("acme_directory_uri").isEmpty && Self.domains(of: request).allSatisfy { mapping[$0]?.int != nil }
        }
    }

    /// Adds what the form does not ask: a request for a web server's certificate names its uses.
    func prepared(_ draft: Draft) -> Draft {
        var draft = draft
        switch self {
        case .request:
            let isRSA = draft.text("key_type") == "RSA"
            if !isRSA { draft["key_length"] = .null }
            draft["cert_extensions"] = .object([
                "BasicConstraints": .object(["enabled": .bool(true), "ca": .bool(false), "extension_critical": .bool(true)]),
                "ExtendedKeyUsage": .object(["enabled": .bool(true), "usages": .array([.string("SERVER_AUTH")]), "extension_critical": .bool(false)]),
                "KeyUsage": .object(["enabled": .bool(true), "digital_signature": .bool(true), isRSA ? "key_encipherment" : "key_agreement": .bool(true), "extension_critical": .bool(true)])])
        case .acme(let request): draft["csr_id"] = request["id"]
        default: break
        }
        return draft
    }
}

struct CertificateForm: View {
    let kind: CertificateKind
    let saved: () async -> Void
    @State private var draft: Draft
    @State private var countries: [(value: String, title: String)] = []
    @State private var curves: [String] = []
    @State private var servers: [(value: String, title: String)] = []
    @State private var providers: [(id: Int64, title: String)] = []

    init(kind: CertificateKind, saved: @escaping () async -> Void) {
        self.kind = kind
        self.saved = saved
        _draft = State(initialValue: kind.blank)
    }

    var body: some View {
        ServerForm(title: kind.title, submitLabel: "Create", shownFields: ["name", "certificate", "privatekey", "CSR", "passphrase", "common", "country", "state", "city", "organization", "organizational_unit", "email", "key_length", "renew_days", "acme_directory_uri"],
                   canSubmit: kind.isComplete(draft), isLong: true) {
            try await TrueNASNetworkManager.shared.sendFollowing("certificate.create", [kind.prepared(draft).any], title: kind.title)
            Notices.shared.show("\(draft.text("name")) created")
            await saved()
        } fields: { errors in
            Section { TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required") }
            switch kind {
            case .imported:
                pem("Certificate", "certificate", errors, "Followed by any intermediate certificates.")
                pem("Private Key", "privatekey", errors, "Leave empty only for a certificate that this server should trust.", emptyAsNull: true)
                passphrase(errors)
                Section { Toggle("Trust it on this server", isOn: $draft.bool("add_to_trusted_store")) }
            case .importedRequest:
                pem("Signing Request", "CSR", errors, "")
                pem("Private Key", "privatekey", errors, "")
                passphrase(errors)
            case .request:
                Section {
                    Picker("Key", selection: $draft.text("key_type")) { Text("RSA").tag("RSA"); Text("Elliptic curve").tag("EC") }
                    if draft.text("key_type") == "RSA" {
                        Picker("Key length", selection: Binding(get: { draft["key_length"].int ?? 2048 }, set: { draft["key_length"] = .int($0) })) { Text(verbatim: "2048").tag(Int64(2048)); Text(verbatim: "4096").tag(Int64(4096)) }
                    } else {
                        Picker("Curve", selection: $draft.text("ec_curve")) { ForEach(curves.isEmpty ? ["SECP384R1"] : curves, id: \.self) { Text($0).tag($0) } }
                    }
                    Picker("Signature", selection: $draft.text("digest_algorithm")) { ForEach(["SHA224", "SHA256", "SHA384", "SHA512"], id: \.self) { Text($0).tag($0) } }
                }
                StringListSection(title: "Valid For", prompt: "nas.example.com", footer: "Every name and address people use to reach the server. At least one.", items: $draft.strings("san"))
                Section("Owner") {
                    TextSetting(title: "Common name", key: "common", draft: $draft, errors: errors, prompt: "nas.example.com", emptyAsNull: true)
                    ValidatedField(key: "country", errors: errors) {
                        Picker("Country", selection: $draft.text("country", emptyAsNull: true)) { Text("None").tag(""); ForEach(countries, id: \.value) { Text($0.title).tag($0.value) } }.pickerStyle(.navigationLink)
                    }
                    TextSetting(title: "State", key: "state", draft: $draft, errors: errors, emptyAsNull: true)
                    TextSetting(title: "City", key: "city", draft: $draft, errors: errors, emptyAsNull: true)
                    TextSetting(title: "Organization", key: "organization", draft: $draft, errors: errors, emptyAsNull: true)
                    TextSetting(title: "Department", key: "organizational_unit", draft: $draft, errors: errors, emptyAsNull: true)
                    TextSetting(title: "Email", key: "email", draft: $draft, errors: errors, emptyAsNull: true)
                }
            case .acme(let request):
                Section {
                    Picker("Service", selection: $draft.text("acme_directory_uri")) {
                        ForEach(servers, id: \.value) { Text($0.title).tag($0.value) }
                        if !servers.contains(where: { $0.value == draft.text("acme_directory_uri") }) { Text("Let's Encrypt").tag(draft.text("acme_directory_uri")) }
                    }
                    .pickerStyle(.navigationLink)
                    NumberSetting(title: "Renew days before expiry", key: "renew_days", draft: $draft, errors: errors, prompt: "10")
                    Toggle("I accept the service's terms", isOn: $draft.bool("tos"))
                }
                Section {
                    if providers.isEmpty { Text("Add a DNS provider first, on the Certificates page.").foregroundStyle(.secondary) }
                    let mapping = $draft.object("dns_mapping")
                    ForEach(CertificateKind.domains(of: request), id: \.self) { ReferencePicker(title: $0, key: $0, draft: mapping, options: providers) }
                } header: { Text("DNS Provider of Each Name") } footer: { Text("The server adds a record there for a moment, to show that you own the name.") }
            }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            switch kind {
            case .request:
                countries = await network.fetchChoices("certificate.country_choices")
                curves = await network.fetchChoices("certificate.ec_curve_choices").map(\.value)
            case .acme:
                servers = await network.fetchChoices("certificate.acme_server_choices")
                providers = ((try? await network.call(method: "acme.dns.authenticator.query", as: [Draft].self)) ?? []).compactMap { entry in entry["id"].int.map { ($0, entry.text("name")) } }
            default: break
            }
        }
    }

    private func pem(_ title: String, _ key: String, _ errors: FormErrors, _ footer: String, emptyAsNull: Bool = false) -> some View {
        Section {
            ValidatedField(key: key, errors: errors) {
                TextField("-----BEGIN …", text: $draft.text(key, emptyAsNull: emptyAsNull), axis: .vertical)
                    .font(.caption.monospaced()).lineLimit(3...8).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .accessibilityLabel(title)
            }
            PasteButton(payloadType: String.self) { texts in
                Task { @MainActor in if let text = texts.first { draft[key] = .string(text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n") } }
            }
        } header: { Text(title) } footer: { if !footer.isEmpty { Text(footer) } }
    }

    private func passphrase(_ errors: FormErrors) -> some View {
        Section { ValidatedField(key: "passphrase", errors: errors) { SecureField("Passphrase of the key, if it has one", text: $draft.text("passphrase", emptyAsNull: true)).notSavedByiOS() } }
    }
}

// MARK: - DNS providers

enum DNSProvider {
    struct Field { let key: String; let title: String; var isSecret = true; var isNumber = false }
    static let all: [(id: String, title: String, fields: [Field])] = [
        ("cloudflare", "Cloudflare", [.init(key: "api_token", title: "API token"), .init(key: "cloudflare_email", title: "Account email", isSecret: false), .init(key: "api_key", title: "Global API key")]),
        ("digitalocean", "DigitalOcean", [.init(key: "digitalocean_token", title: "Token")]),
        ("route53", "Amazon Route 53", [.init(key: "access_key_id", title: "Access key", isSecret: false), .init(key: "secret_access_key", title: "Secret key")]),
        ("OVH", "OVH", [.init(key: "application_key", title: "Application key", isSecret: false), .init(key: "application_secret", title: "Application secret"),
                        .init(key: "consumer_key", title: "Consumer key"), .init(key: "endpoint", title: "Endpoint", isSecret: false)]),
        ("shell", "Script", [.init(key: "script", title: "Script", isSecret: false), .init(key: "user", title: "Run as", isSecret: false),
                             .init(key: "timeout", title: "Time limit (seconds)", isSecret: false, isNumber: true), .init(key: "delay", title: "Wait (seconds)", isSecret: false, isNumber: true)])
    ]
    static func blank(_ id: String) -> [String: JSONValue] {
        var values: [String: JSONValue] = ["authenticator": .string(id)]
        switch id {
        case "OVH":   values["endpoint"] = .string("ovh-eu")
        case "shell": values["user"] = .string("nobody"); values["timeout"] = .int(60); values["delay"] = .int(60)
        default:      break
        }
        return values
    }
    static func isComplete(_ attributes: Draft) -> Bool {
        let id = attributes.text("authenticator")
        if id == "cloudflare" { return !attributes.text("api_token").isEmpty || (!attributes.text("cloudflare_email").isEmpty && !attributes.text("api_key").isEmpty) }
        return all.first { $0.id == id }?.fields.allSatisfy { !attributes.text($0.key).isEmpty } ?? true
    }
}

extension ObjectType {
    static let dnsAuthenticator = ObjectType(
        service: "acme.dns.authenticator", name: "DNS Provider", plural: "DNS Providers", icon: "network.badge.shield.half.filled",
        explanation: "Used to show an ACME service that you own a domain.", shownFields: ["name"],
        blank: Draft(["name": .string(""), "attributes": .object(DNSProvider.blank("cloudflare"))]),
        title: { $0.text("name") },
        detail: { entry in
            let id = entry["attributes"].object?["authenticator"]?.string ?? ""
            return DNSProvider.all.first { $0.id == id }?.title ?? id
        },
        isValid: { !$0.text("name").isEmpty && DNSProvider.isComplete(Draft($0["attributes"].object ?? [:])) },
        deletionEffects: { _ in ["Certificates that use it are no longer renewed."] }, sendsEverything: true)
}

struct DNSAuthenticatorFields: View {
    @Binding var draft: Draft
    let errors: FormErrors

    var body: some View {
        let attributes = $draft.object("attributes")
        let id = attributes.wrappedValue.text("authenticator")
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            // The server does not let an existing one change its provider.
            Picker("Provider", selection: Binding(get: { id }, set: { draft["attributes"] = .object(DNSProvider.blank($0)) })) {
                ForEach(DNSProvider.all, id: \.id) { Text($0.title).tag($0.id) }
                if !DNSProvider.all.contains(where: { $0.id == id }) { Text(id).tag(id) }
            }
            .disabled(draft.has("id"))
        }
        Section {
            ForEach(DNSProvider.all.first { $0.id == id }?.fields ?? [], id: \.key) { field in
                if field.isNumber { NumberSetting(title: field.title, key: field.key, draft: attributes, errors: errors) }
                else if field.isSecret {
                    LabeledContent(field.title) { SecureField(id == "cloudflare" ? "None" : "Required", text: attributes.text(field.key, emptyAsNull: true)).notSavedByiOS().multilineTextAlignment(.trailing) }
                } else { TextSetting(title: field.title, key: field.key, draft: attributes, errors: errors, prompt: id == "cloudflare" ? "None" : "Required", emptyAsNull: true) }
            }
        } footer: { if id == "cloudflare" { Text("Enter either a token, or the email and global key.") } }
    }
}
