import SwiftUI

enum AlertLevels {
    static let all = ["INFO", "NOTICE", "WARNING", "ERROR", "CRITICAL", "ALERT", "EMERGENCY"]
}

// MARK: - Email

struct EmailForm: View {
    var body: some View {
        ConfigForm(title: "Email", service: "mail", shownFields: ["fromemail", "fromname", "outgoingserver", "port", "user", "pass"]) { $draft, errors in
            EmailFields(draft: $draft, errors: errors)
        }
    }
}

private struct EmailFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var recipient = ""
    @State private var isSending = false
    @State private var outcome: String?

    private var provider: String? { draft["oauth"].object?["provider"]?.string }

    var body: some View {
        Section {
            TextSetting(title: "From", key: "fromemail", draft: $draft, errors: errors, prompt: "nas@example.com")
            TextSetting(title: "Name", key: "fromname", draft: $draft, errors: errors)
        }
        if let provider {
            Section {
                LabeledContent("Sends through", value: provider.capitalized)
                Button("Use a Mail Server Instead", systemImage: "server.rack") { draft["oauth"] = .null }
            } footer: { Text("Signing in to \(provider.capitalized) again needs the web interface.") }
        } else {
            Section {
                TextSetting(title: "Server", key: "outgoingserver", draft: $draft, errors: errors, prompt: "smtp.example.com")
                NumberSetting(title: "Port", key: "port", draft: $draft, errors: errors, prompt: "587")
                Picker("Encryption", selection: $draft.text("security")) { Text("None").tag("PLAIN"); Text("TLS").tag("SSL"); Text("STARTTLS").tag("TLS") }
                if draft.has("validate_certificate"), draft.text("security") != "PLAIN" { Toggle("Check its certificate", isOn: $draft.bool("validate_certificate")) }
                Toggle("Sign in", isOn: $draft.bool("smtp"))
                if draft.bool("smtp") {
                    TextSetting(title: "User", key: "user", draft: $draft, errors: errors, prompt: "Required", emptyAsNull: true)
                    ValidatedField(key: "pass", errors: errors) { SecureField("Password", text: $draft.text("pass", emptyAsNull: true)).notSavedByiOS() }
                }
            } header: { Text("Mail Server") } footer: {
                if draft.text("security") == "PLAIN", draft.bool("smtp") { Text("Without encryption, the password can be read on the way.").foregroundStyle(.orange) }
            }
        }
        Section {
            TextField("Send to", text: $recipient, prompt: Text("The administrators")).keyboardType(.emailAddress).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button { test() } label: { HStack { Label("Send Test Message", systemImage: "paperplane"); if isSending { Spacer(); ProgressView().controlSize(.small) } } }
                .disabled(isSending).requires("mail.send")
            if let outcome { Text(outcome).font(.callout).foregroundStyle(.secondary) }
        } header: { Text("Test") } footer: { Text("Uses the settings above, even before they are saved.") }
    }

    private func test() {
        var message: [String: Any] = ["subject": "Test message", "text": "This is a test message from TrueNAS. Email works."]
        let address = recipient.trimmingCharacters(in: .whitespaces)
        if !address.isEmpty { message["to"] = [address] }
        var config = draft
        config.values["id"] = nil
        isSending = true
        outcome = nil
        Task {
            do {
                let params = try JSONSerialization.data(withJSONObject: [message, config.any] as [Any])
                try await TrueNASNetworkManager.shared.runJob("mail.send", params, title: "Send test message")
                outcome = "Sent."
            } catch { outcome = error.localizedDescription }
            isSending = false
        }
    }
}

// MARK: - Services that carry alerts

/// What each kind of alert service needs to know.
struct AlertServiceKind {
    enum Input { case text, secret, number, toggle, list, choice([String]) }
    struct Field { let key: String; let title: String; var input = Input.text; var isOptional = false }
    let type: String
    let title: String
    let fields: [Field]

    static let all: [AlertServiceKind] = [
        .init(type: "Mail", title: "Email", fields: [.init(key: "email", title: "Address", isOptional: true)]),
        .init(type: "Slack", title: "Slack", fields: [.init(key: "url", title: "Webhook URL", input: .secret)]),
        .init(type: "Telegram", title: "Telegram", fields: [.init(key: "bot_token", title: "Bot token", input: .secret), .init(key: "chat_ids", title: "Chat IDs", input: .list)]),
        .init(type: "Mattermost", title: "Mattermost", fields: [.init(key: "url", title: "Webhook URL", input: .secret), .init(key: "username", title: "User name"),
                                                               .init(key: "channel", title: "Channel", isOptional: true), .init(key: "icon_url", title: "Icon URL", isOptional: true)]),
        .init(type: "PagerDuty", title: "PagerDuty", fields: [.init(key: "service_key", title: "Service key", input: .secret), .init(key: "client_name", title: "Client name")]),
        .init(type: "OpsGenie", title: "OpsGenie", fields: [.init(key: "api_key", title: "API key", input: .secret), .init(key: "api_url", title: "API URL", isOptional: true)]),
        .init(type: "VictorOps", title: "VictorOps", fields: [.init(key: "api_key", title: "API key", input: .secret), .init(key: "routing_key", title: "Routing key")]),
        .init(type: "AWSSNS", title: "AWS SNS", fields: [.init(key: "region", title: "Region"), .init(key: "topic_arn", title: "Topic ARN"), .init(key: "aws_access_key_id", title: "Access key"),
                                                        .init(key: "aws_secret_access_key", title: "Secret key", input: .secret)]),
        .init(type: "InfluxDB", title: "InfluxDB", fields: [.init(key: "host", title: "Host"), .init(key: "username", title: "User name"), .init(key: "password", title: "Password", input: .secret),
                                                           .init(key: "database", title: "Database"), .init(key: "series_name", title: "Series")]),
        .init(type: "SNMPTrap", title: "SNMP Trap", fields: [.init(key: "host", title: "Host"), .init(key: "port", title: "Port", input: .number), .init(key: "v3", title: "SNMP version 3", input: .toggle),
                                                            .init(key: "community", title: "Community", isOptional: true), .init(key: "v3_username", title: "User name (v3)", isOptional: true),
                                                            .init(key: "v3_authprotocol", title: "Sign-in (v3)", input: .choice(["MD5", "SHA", "128SHA224", "192SHA256", "256SHA384", "384SHA512"]), isOptional: true),
                                                            .init(key: "v3_authkey", title: "Sign-in key (v3)", input: .secret, isOptional: true),
                                                            .init(key: "v3_privprotocol", title: "Encryption (v3)", input: .choice(["DES", "3DESEDE", "AESCFB128", "AESCFB192", "AESCFB256", "AESBLUMENTHALCFB192", "AESBLUMENTHALCFB256"]), isOptional: true),
                                                            .init(key: "v3_privkey", title: "Encryption key (v3)", input: .secret, isOptional: true)])
    ]
    static func of(_ type: String) -> AlertServiceKind? { all.first { $0.type == type } }

    /// What the settings start with. Optional text is "" or null, depending on what the server takes.
    var blank: [String: JSONValue] {
        var values: [String: JSONValue] = ["type": .string(type)]
        for field in fields {
            switch field.input {
            case .toggle: values[field.key] = .bool(false)
            case .number: values[field.key] = .int(162)
            case .list:   values[field.key] = .array([])
            default:      values[field.key] = type == "SNMPTrap" && field.isOptional ? .null : .string("")
            }
        }
        return values
    }

    func isComplete(_ attributes: Draft) -> Bool {
        fields.allSatisfy { field in
            if field.isOptional { return true }
            switch field.input {
            case .toggle: return true
            case .number: return attributes[field.key].int != nil
            case .list:   return attributes[field.key].array?.isEmpty == false
            default:      return !attributes.text(field.key).isEmpty
            }
        }
    }
}

extension ObjectType {
    static let alertService = ObjectType(
        service: "alertservice", name: "Alert Service", plural: "Alert Services", icon: "bell.badge",
        explanation: "Where the server sends its alerts.", shownFields: ["name"],
        blank: Draft(["name": .string(""), "level": .string("WARNING"), "enabled": .bool(true), "attributes": .object(AlertServiceKind.all[0].blank)]),
        title: { $0.text("name") },
        detail: { service in
            let type = service["attributes"].object?["type"]?.string ?? ""
            return "\(AlertServiceKind.of(type)?.title ?? type), \(service.text("level").capitalized) and up\(service.bool("enabled") ? "" : ", off")"
        },
        isValid: { service in
            let attributes = Draft(service["attributes"].object ?? [:])
            return !service.text("name").isEmpty && AlertServiceKind.of(attributes.text("type"))?.isComplete(attributes) != false
        },
        normalize: { service in
            var service = service
            service.values["type__title"] = nil
            return service
        },
        deletionEffects: { _ in ["Alerts are no longer sent there."] }, sendsEverything: true)
}

struct AlertServiceFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var isTesting = false
    @State private var outcome: String?

    var body: some View {
        let attributes = $draft.object("attributes")
        let type = attributes.wrappedValue.text("type")
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            Picker("Send by", selection: Binding(get: { type }, set: { new in if let kind = AlertServiceKind.of(new) { draft["attributes"] = .object(kind.blank) } })) {
                ForEach(AlertServiceKind.all, id: \.type) { Text($0.title).tag($0.type) }
                if AlertServiceKind.of(type) == nil { Text(type).tag(type) }
            }
            Picker("Alerts from", selection: $draft.text("level")) { ForEach(AlertLevels.all, id: \.self) { Text($0.capitalized).tag($0) } }
            Toggle("Enabled", isOn: $draft.bool("enabled"))
        }
        if let kind = AlertServiceKind.of(type) {
            let plain = kind.fields.filter { if case .list = $0.input { false } else { true } }
            Section {
                ForEach(plain, id: \.key) { field in input(field, attributes) }
            } header: { Text(kind.title) } footer: { if type == "Mail" { Text("Without an address, the administrators get it. The mail server is set under Email.") } }
            ForEach(kind.fields.filter { if case .list = $0.input { true } else { false } }, id: \.key) { field in
                StringListSection(title: field.title, prompt: "-1001234567890", items: Binding(
                    get: { attributes.wrappedValue[field.key].array?.compactMap { $0.int.map(String.init) } ?? [] },
                    set: { attributes.wrappedValue[field.key] = .array($0.compactMap { Int64($0) }.map(JSONValue.int)) }))
            }
        }
        Section {
            Button { test() } label: { HStack { Label("Send Test Alert", systemImage: "paperplane"); if isTesting { Spacer(); ProgressView().controlSize(.small) } } }
                .disabled(isTesting || !ObjectType.alertService.isValid(draft)).requires("alertservice.test")
            if let outcome { Text(outcome).font(.callout).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func input(_ field: AlertServiceKind.Field, _ attributes: Binding<Draft>) -> some View {
        let isNullable = attributes.wrappedValue.text("type") == "SNMPTrap" && field.isOptional
        switch field.input {
        case .text:   TextSetting(title: field.title, key: field.key, draft: attributes, errors: errors, prompt: field.isOptional ? "None" : "Required", emptyAsNull: isNullable)
        case .secret: LabeledContent(field.title) { SecureField(field.isOptional ? "None" : "Required", text: attributes.text(field.key, emptyAsNull: isNullable)).notSavedByiOS().multilineTextAlignment(.trailing) }
        case .number: NumberSetting(title: field.title, key: field.key, draft: attributes, errors: errors)
        case .toggle: Toggle(field.title, isOn: attributes.bool(field.key))
        case .choice(let choices):
            Picker(field.title, selection: attributes.text(field.key, emptyAsNull: true)) { Text("None").tag(""); ForEach(choices, id: \.self) { Text($0).tag($0) } }
        case .list:   EmptyView()
        }
    }

    private func test() {
        var sent = draft
        sent.values["id"] = nil
        isTesting = true
        outcome = nil
        Task {
            do {
                let worked = try await TrueNASNetworkManager.shared.call(method: "alertservice.test", params: JSONSerialization.data(withJSONObject: [sent.any]), as: Bool.self)
                outcome = worked ? "Sent. Check that it arrived." : "The server could not send it. Check the settings."
            } catch { outcome = error.localizedDescription }
            isTesting = false
        }
    }
}

// MARK: - Rules

/// How serious each kind of alert is, and how soon it is sent.
struct AlertRulesView: View {
    private struct Category: Decodable, Identifiable {
        struct Kind: Decodable, Identifiable { let id: String; let title: String; let level: String }
        let id: String
        let title: String
        let classes: [Kind]
    }
    static let policies = ["IMMEDIATELY", "HOURLY", "DAILY", "NEVER"]
    @State private var categories: [Category] = []
    @State private var rules = Draft()
    @State private var failures = LoadFailures()
    @State private var search = ""
    @State private var problem: String?

    var body: some View {
        ListState(isEmpty: categories.isEmpty, failures: failures, sections: ["alert rules"], empty: EmptyText("No Alert Rules", icon: "bell", detail: ""), refresh: load) {
            List {
                ForEach(categories) { category in
                    let kinds = category.classes.filter { search.isEmpty || $0.title.localizedStandardContains(search) }
                    if !kinds.isEmpty { Section(category.title) { ForEach(kinds) { row($0) } } }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { ListSearchBar(text: $search, prompt: "Search alerts") }
        .navigationTitle("Alert Rules")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .accessNotice("alertclasses.update")
        .errorAlert($problem)
        .task { await load() }
    }

    private func row(_ kind: Category.Kind) -> some View {
        let rule = Draft(rules[kind.id].object ?? [:])
        let level = rule.text("level").isEmpty ? kind.level : rule.text("level")
        let policy = rule.text("policy").isEmpty ? "IMMEDIATELY" : rule.text("policy")
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(kind.title)
                Text("\(level.capitalized), \(policy == "NEVER" ? "never sent" : policy.lowercased())").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Menu("Change \(kind.title)", systemImage: "slider.horizontal.3") {
                Picker("Level", selection: Binding(get: { level }, set: { set(kind, "level", $0) })) { ForEach(AlertLevels.all, id: \.self) { Text($0.capitalized).tag($0) } }.pickerStyle(.menu)
                Picker("Send", selection: Binding(get: { policy }, set: { set(kind, "policy", $0) })) { ForEach(Self.policies, id: \.self) { Text($0.capitalized).tag($0) } }.pickerStyle(.menu)
                if !rule.isEmpty { Button("Back to Default", systemImage: "arrow.uturn.backward") { set(kind, nil, "") } }
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).requires("alertclasses.update")
        }
    }

    private func load() async {
        let network = TrueNASNetworkManager.shared
        if let value = failures.value("alert rules", await attempt { try await network.call(method: "alert.list_categories", as: [Category].self) }) { categories = value }
        switch await attempt({ try await network.fetchDraft("alertclasses.config") }) {
        case .success(let config): rules = Draft(config["classes"].object ?? [:])
        // Saving sends every rule, so rules that did not load must not be edited.
        case .failure(let error): categories = []; _ = failures.value("alert rules", Result<Draft, any Error>.failure(error))
        }
    }

    private func set(_ kind: Category.Kind, _ key: String?, _ value: String) {
        let old = rules
        if let key {
            var rule = rules[kind.id].object ?? [:]
            rule[key] = .string(value)
            rules[kind.id] = .object(rule)
        } else { rules.values[kind.id] = nil }
        let new = rules
        Task {
            do { try await TrueNASNetworkManager.shared.updateConfig("alertclasses.update", Draft(["classes": .object(new.values)])) }
            catch { rules = old; problem = error.localizedDescription }
        }
    }
}
