import SwiftUI

// MARK: - TrueNAS Connect

struct TrueNASConnectView: View {
    @State private var config: Draft?
    @State private var problem: String?
    @State private var isWorking = false
    @State private var pending: PendingAction?
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            if let config {
                Section {
                    LabeledContent("TrueNAS Connect", value: config.bool("enabled") ? "On" : "Off")
                    if config.bool("enabled") {
                        LabeledContent("Status") { Text(config.text("status_reason")).multilineTextAlignment(.trailing) }
                        if !config.text("tier").isEmpty { LabeledContent("Plan", value: config.text("tier").capitalized) }
                    }
                } footer: { Text("Manage this server from TrueNAS's website. It sends information about the server to TrueNAS.") }
                Section {
                    if config.bool("enabled") {
                        if Self.canLink(config.text("status")) { Button("Link to Your Account", systemImage: "link") { link() }.disabled(isWorking) }
                        DestructiveRow("Turn Off", systemImage: "xmark.circle") {
                            pending = PendingAction(title: "Turn Off TrueNAS Connect", target: "TrueNAS Connect", effects: ["The server is unlinked from your account.", "Its web address from TrueNAS Connect stops working."], button: "Turn Off") { set(false) }
                        }
                    } else { Button("Turn On", systemImage: "power") { set(true) }.disabled(isWorking) }
                }
                .requires("tn_connect.update")
            } else if problem == nil { ProgressView() }
        }
        .tightTop()
        .navigationTitle("TrueNAS Connect")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .confirmation($pending)
        .errorAlert($problem)
        .refreshable { await load() }
        .task {
            await load()
            // Linking finishes on the website, so this page has to keep looking.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled, let new = try? await TrueNASNetworkManager.shared.fetchDraft("tn_connect.config") { config = new }
            }
        }
    }

    static func canLink(_ status: String) -> Bool { ["CLAIM_TOKEN_MISSING", "REGISTRATION_FINALIZATION_TIMEOUT", "REGISTRATION_FINALIZATION_WAITING"].contains(status) }

    private func load() async {
        do { config = try await TrueNASNetworkManager.shared.fetchDraft("tn_connect.config") }
        catch is CancellationError {}
        catch { problem = error.localizedDescription }
    }

    private func set(_ enabled: Bool) {
        isWorking = true
        Task {
            do { try await TrueNASNetworkManager.shared.updateConfig("tn_connect.update", Draft(["enabled": .bool(enabled)])) }
            catch { problem = error.localizedDescription }
            await load()
            isWorking = false
        }
    }

    private func link() {
        isWorking = true
        Task {
            do {
                let network = TrueNASNetworkManager.shared
                // One that is still waiting has a token already, and the server refuses another.
                if config?.text("status") != "REGISTRATION_FINALIZATION_WAITING" { try await network.send("tn_connect.generate_claim_token", []) }
                let address = try await network.call(method: "tn_connect.get_registration_uri", as: String.self)
                guard let url = URL(string: address), url.scheme == "https" else { throw NetworkError.connectionFailed("The server gave no address to open") }
                openURL(url)
            } catch { problem = error.localizedDescription }
            await load()
            isWorking = false
        }
    }
}

// MARK: - TrueCommand

struct TrueCommandForm: View {
    var body: some View {
        ConfigForm(title: "TrueCommand", service: "truecommand", shownFields: ["api_key", "enabled"]) { $draft, errors in
            Section {
                LabeledContent("Status") { Text(draft["status_reason"].string ?? draft.text("status").capitalized).multilineTextAlignment(.trailing) }
                if !draft.text("remote_ip_address").isEmpty { LabeledContent("Address", value: draft.text("remote_ip_address")) }
            }
            Section {
                ValidatedField(key: "enabled", errors: errors) { Toggle("Connect to TrueCommand Cloud", isOn: $draft.bool("enabled")) }
                ValidatedField(key: "api_key", errors: errors) { LabeledContent("API key") { SecretField("16 characters", text: $draft.text("api_key", emptyAsNull: true)).multilineTextAlignment(.trailing) } }
            } footer: { Text("Lets your TrueCommand account manage this server. The key comes from that account.") }
        }
    }
}

// MARK: - License

struct LicenseView: View {
    @State private var license: Draft?
    @State private var serial = ""
    @State private var isLoaded = false
    @State private var isAdding = false
    @State private var failures = LoadFailures()
    @State private var entitlements: [(name: String, isEntitled: Bool, message: String)] = []
    @State private var problem: String?

    var body: some View {
        List {
            if let license {
                Section {
                    row("Type", license["type"].string ?? license["contract_type"].string)
                    row("Model", license["model"].string)
                    row("Support contract", license["contract_type"].string)
                    row("Issued", license["issued_at"].string)
                    row("Expires", license["contract_end"].string ?? license["contract_end"].object?["$value"]?.string)
                    row("Serial numbers", license.strings("serials").joined(separator: ", "))
                }
                let features = license["features"].array ?? []
                if !features.isEmpty {
                    Section("Features") {
                        ForEach(Array(features.enumerated()), id: \.offset) { _, feature in
                            let details = Draft(feature.object ?? [:])
                            LabeledContent(feature.string ?? details.text("name")) { if let end = details["expires_at"].string ?? details["expires_at"].object?["$value"]?.string { Text("until \(end)") } }
                        }
                    }
                }
            } else if isLoaded { Section { Label("Community Edition, without a license", systemImage: "person.3") } } else { ProgressView() }
            if !entitlements.isEmpty {
                Section("What This Server May Use") {
                    ForEach(entitlements, id: \.name) { item in
                        LabeledContent {
                            Image(systemName: item.isEntitled ? "checkmark.circle.fill" : "minus.circle").foregroundStyle(item.isEntitled ? .green : .secondary).accessibilityLabel(item.isEntitled ? "Included" : "Not included")
                        } label: {
                            Text(item.name.replacing("_", with: " ").capitalized)
                            if !item.isEntitled, !item.message.isEmpty { Text(item.message) }
                        }
                    }
                }
            }
            Section {
                if !serial.isEmpty { LabeledContent("This server's serial number") { Text(serial).textSelection(.enabled) } }
                Button(license == nil ? "Add License" : "Replace License", systemImage: "key") { isAdding = true }.requires("truenas.license.upload")
            }
        }
        .tightTop()
        .navigationTitle("License")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .loadFailures(failures)
        .sheet(isPresented: $isAdding) { LicenseForm { await load() } }
        .errorAlert($problem)
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder private func row(_ title: String, _ value: String?) -> some View { if let value, !value.isEmpty { LabeledContent(title, value: value) } }

    private func load() async {
        do {
            let network = TrueNASNetworkManager.shared
            let info = try await network.fetchDraft("system.info")
            serial = info.text("system_serial")
            let found = AccountAccess.shared.isAtLeast(27) ? try await network.call(method: "truenas.license.info", as: JSONValue.self) : info["license"]
            license = found.object.map(Draft.init)
            isLoaded = true
            if AccountAccess.shared.isAtLeast(27), let all = failures.extra("what this server may use", await attempt { try await network.fetchDraft("truenas.entitlements.info") })?["features"].object {
                entitlements = all.map { ($0.key, $0.value.object?["entitled"]?.bool ?? false, $0.value.object?["message"]?.string ?? "") }.sorted { $0.name < $1.name }
            }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
}

private struct LicenseForm: View {
    let saved: () async -> Void
    @State private var text = ""

    var body: some View {
        ServerForm(title: "License", submitLabel: "Add", shownFields: ["license"], canSubmit: !text.isEmpty) {
            try await TrueNASNetworkManager.shared.send(AccountAccess.shared.isAtLeast(27) ? "truenas.license.upload" : "system.license_update", [text])
            Notices.shared.show("License added")
            await saved()
        } fields: { errors in
            Section {
                ValidatedField(key: "license", errors: errors) {
                    TextField("Paste the license here", text: $text, axis: .vertical).font(.caption.monospaced()).lineLimit(4...10).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
            } footer: { Text("TrueNAS sends it to you as text. On a pair of servers, both get it.") }
        }
    }
}

// MARK: - Support

struct SupportView: View {
    @State private var isLicensed = false
    @State private var hasProactive = false
    @State private var failures = LoadFailures()
    @State private var sheet: Sheet?
    private enum Sheet: String, Identifiable { case ticket, contacts; var id: String { rawValue } }

    var body: some View {
        List {
            if isLicensed {
                Section {
                    Button("Contact Support", systemImage: "envelope") { sheet = .ticket }.requires("support.new_ticket")
                    if hasProactive { Button("Proactive Support", systemImage: "phone.badge.checkmark") { sheet = .contacts }.requires("support.update") }
                } footer: { Text("Your support contract covers this server.") }
            }
            Section {
                Link(destination: URL(string: "https://forums.truenas.com")!) { Label("Community Forum", systemImage: "bubble.left.and.bubble.right") }
                Link(destination: URL(string: "https://ixsystems.atlassian.net")!) { Label("Report a Bug", systemImage: "ladybug") }
                Link(destination: URL(string: "https://www.truenas.com/docs/")!) { Label("Documentation", systemImage: "book") }
            } footer: { Text("A bug report usually needs the debug file. Save it from the Settings page.") }
        }
        .tightTop()
        .navigationTitle("Support")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .loadFailures(failures)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .ticket:   TicketForm()
            case .contacts: ProactiveSupportForm()
            }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            if AccountAccess.shared.isAtLeast(27) {
                let check = failures.extra("the support contract", await attempt { try await network.call(method: "truenas.entitlements.info", as: Draft.self) })
                isLicensed = check?["features"].object?["SUPPORT"]?.object?["entitled"]?.bool ?? false
            } else { isLicensed = failures.extra("the support contract", await attempt { try await network.fetchDraft("system.info") })?["license"].object != nil }
            hasProactive = failures.extra("proactive support", await attempt { try await network.call(method: "support.is_available", as: Bool.self) }) ?? false
        }
    }
}

private struct TicketForm: View {
    @State private var draft = Draft(["title": .string(""), "body": .string(""), "category": .string("BUG"), "criticality": .string("inquiry"), "environment": .string("production"),
                                      "name": .string(""), "email": .string(""), "phone": .string(""), "attach_debug": .bool(true)])

    var body: some View {
        ServerForm(title: "Contact Support", submitLabel: "Send", shownFields: ["title", "body", "name", "email", "phone"],
                   canSubmit: ["title", "body", "name", "email", "phone"].allSatisfy { !draft.text($0).isEmpty }, isLong: true) {
            try await JobCenter.shared.launch("support.new_ticket", JSONSerialization.data(withJSONObject: [draft.any]), title: "Send support request")
        } fields: { errors in
            Section {
                TextSetting(title: "Subject", key: "title", draft: $draft, errors: errors, prompt: "Required")
                ValidatedField(key: "body", errors: errors) { TextField("What happens, and since when", text: $draft.text("body"), axis: .vertical).lineLimit(4...12) }
            }
            Section {
                Picker("About", selection: $draft.text("category")) { Text("A bug").tag("BUG"); Text("Hardware").tag("HARDWARE"); Text("Installation").tag("INSTALL"); Text("Performance").tag("PERFORMANCE") }
                Picker("How serious", selection: $draft.text("criticality")) { Text("A question").tag("inquiry"); Text("Something does not work").tag("loss_functionality"); Text("Nothing works").tag("total_down") }
                Picker("Used for", selection: $draft.text("environment")) { ForEach(["production", "staging", "test", "prototyping", "initial"], id: \.self) { Text($0 == "initial" ? "Being set up" : $0.capitalized).tag($0) } }
            }
            Section("Your Details") {
                TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
                TextSetting(title: "Email", key: "email", draft: $draft, errors: errors, prompt: "Required")
                TextSetting(title: "Phone", key: "phone", draft: $draft, errors: errors, prompt: "Required")
            }
            Section { Toggle("Attach debug file", isOn: $draft.bool("attach_debug")) } footer: { Text("Logs and settings of this server. It helps support find the cause.") }
        }
    }
}

private struct ProactiveSupportForm: View {
    private static let fields = [("name", "Name"), ("title", "Job title"), ("email", "Email"), ("phone", "Phone")]
    var body: some View {
        ConfigForm(title: "Proactive Support", service: "support", shownFields: Set(Self.fields.flatMap { [$0.0, "secondary_\($0.0)"] })) { $draft, errors in
            Section { Toggle("Enabled", isOn: $draft.bool("enabled")) } footer: { Text("The server tells TrueNAS about failures by itself, and TrueNAS contacts these people.") }
            Section("First Contact") { ForEach(Self.fields, id: \.0) { TextSetting(title: $0.1, key: $0.0, draft: $draft, errors: errors, prompt: "Required") } }
            Section("Second Contact") { ForEach(Self.fields, id: \.0) { TextSetting(title: $0.1, key: "secondary_\($0.0)", draft: $draft, errors: errors, prompt: "Required") } }
        }
    }
}
