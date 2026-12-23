import SwiftUI

// MARK: - One share

struct SMBShareDetailView: View {
    let id: Int
    @Environment(SharesViewModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var isEditingAccess = false
    @State private var pending: PendingAction?

    private var share: SMBShare? { vm.smbShares.first { $0.id == id } }

    var body: some View {
        List {
            if let share {
                let purpose = SMBPurpose(rawValue: share.settings.text("purpose"))
                Section {
                    LabeledContent("Path") { Text(share.path).font(.callout.monospaced()) }
                    LabeledContent("Purpose", value: purpose?.title ?? share.settings.text("purpose"))
                    LabeledContent("Status", value: share.isLocked ? "Dataset is locked" : share.enabled ? "Enabled" : "Disabled")
                    if !share.comment.isEmpty { LabeledContent("Comment", value: share.comment) }
                }
                Section("Behaviour") {
                    LabeledContent("Read-only", value: share.readOnly ? "Yes" : "No")
                    LabeledContent("Shown when browsing", value: share.browsable ? "Yes" : "No")
                    LabeledContent("Hidden without access", value: share.settings.bool("access_based_share_enumeration") ? "Yes" : "No")
                    LabeledContent("Audited", value: share.settings["audit"].object?["enable"]?.bool == true ? "Yes" : "No")
                    if share.guestOk { LabeledContent("Guests", value: "Allowed") }
                }
                Section {
                    Button("Edit", systemImage: "pencil") { isEditing = true }.requires("sharing.smb.update")
                    Button("Share Access", systemImage: "person.badge.key") { isEditingAccess = true }.requires("sharing.smb.setacl")
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        pending = PendingAction(title: "Delete Share", target: share.name,
                                                effects: ["\(share.path) stops being shared over SMB. The files in it stay.",
                                                          "Anyone connected to it is disconnected."],
                                                button: "Delete Share") {
                            Task { await vm.delete("sharing.smb.delete", id: id, done: "\(share.name) deleted") }
                        }
                    }
                    .requires("sharing.smb.delete")
                }
            }
        }
        .listStyle(.insetGrouped)
        .tightTop()
        .navigationTitle(share?.name ?? "Share")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .accessNotice("sharing.smb.update")
        .confirmation($pending)
        .sheet(isPresented: $isEditing) { if let share { SMBShareForm(share: share, vm: vm) } }
        .sheet(isPresented: $isEditingAccess) { if let share { SMBAccessForm(share: share.name) } }
        .errorAlert(Bindable(vm).errorMessage)
        .onChange(of: share == nil) { _, isGone in if isGone { dismiss() } }
    }
}

// MARK: - Create and edit

struct SMBShareForm: View {
    let share: SMBShare?
    let vm: SharesViewModel
    @State private var draft: Draft
    private let isAtLeast27 = AccountAccess.shared.isAtLeast(27)

    init(share: SMBShare?, vm: SharesViewModel) {
        self.share = share
        self.vm = vm
        _draft = State(initialValue: share?.settings ?? Draft([
            "purpose": .string(SMBPurpose.standard.rawValue), "name": .string(""), "path": .string(""), "comment": .string(""),
            "enabled": .bool(true), "readonly": .bool(false), "browsable": .bool(true),
            "access_based_share_enumeration": .bool(false), "options": .object([:])]))
    }

    private var purpose: SMBPurpose? { SMBPurpose(rawValue: draft.text("purpose")) }
    private var changes: Draft { SMBShare.changes(to: draft, from: share?.settings) }
    private var canSubmit: Bool {
        guard !changes.isEmpty, !draft.text("name").trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return purpose == .external ? !Draft(draft["options"].object ?? [:]).strings("remote_path").isEmpty : draft.text("path").hasPrefix("/mnt/")
    }

    var body: some View {
        ServerForm(title: share == nil ? "New SMB Share" : "Edit \(share?.name ?? "")", submitLabel: share == nil ? "Create" : "Save",
                   shownFields: ["name", "path", "comment", "purpose"], canSubmit: canSubmit, isLong: true) {
            try await vm.save("sharing.smb", id: share?.id, changes)
        } fields: { errors in
            Section {
                if purpose != .external {
                    ValidatedField(key: "path", errors: errors) { FolderField(title: "Folder", path: folder) }
                }
                ValidatedField(key: "name", errors: errors) {
                    TextField("Name", text: $draft.text("name")).autocorrectionDisabled().accessibilityIdentifier("shareName")
                }
                ValidatedField(key: "comment", errors: errors) { TextField("Comment", text: $draft.text("comment")) }
                Toggle("Enabled", isOn: $draft.bool("enabled"))
            }
            Section {
                ValidatedField(key: "purpose", errors: errors) {
                    Picker("Purpose", selection: chosenPurpose) {
                        ForEach(SMBPurpose.choices(isAtLeast27: isAtLeast27, current: share.flatMap { SMBPurpose(rawValue: $0.settings.text("purpose")) })) {
                            Text($0.title).tag(Optional($0))
                        }
                    }
                }
            } footer: { Text(purpose?.explanation ?? "") }
            if let purpose {
                let options = purpose.options(isAtLeast27: isAtLeast27)
                let rows = options.filter { if case .lines = $0.kind { false } else { true } }
                if !rows.isEmpty { Section { ForEach(rows) { OptionRow(option: $0, options: $draft.object("options")) } } }
                ForEach(options.filter { if case .lines = $0.kind { true } else { false } }) { option in
                    StringListSection(title: option.title, prompt: option.key == "remote_path" ? "server\\share" : "Address or network",
                                      footer: option.key == "hostsallow" ? "Leave both lists empty to allow everyone." : "",
                                      items: $draft.object("options").strings(option.key))
                }
            }
            Section {
                Toggle("Read-only", isOn: $draft.bool("readonly"))
                Toggle("Show when browsing", isOn: $draft.bool("browsable"))
                Toggle("Hide from people without access", isOn: $draft.bool("access_based_share_enumeration"))
                Toggle("Audit access", isOn: $draft.object("audit").bool("enable"))
            } footer: { Text("Audited shares record who opened and changed files.") }
        }
    }

    /// Suggests the folder's name for a new share.
    private var folder: Binding<String> {
        Binding(get: { draft.text("path") }, set: { new in
            let old = (draft.text("path") as NSString).lastPathComponent
            if share == nil, draft.text("name").isEmpty || draft.text("name") == old {
                draft["name"] = .string(new.hasPrefix("/mnt/") ? (new as NSString).lastPathComponent : "")
            }
            draft["path"] = .string(new)
        })
    }

    /// Each purpose has options of its own, so changing it starts them afresh.
    private var chosenPurpose: Binding<SMBPurpose?> {
        Binding(get: { purpose }, set: { new in
            guard let new, new != purpose else { return }
            let isOriginal = new.rawValue == share?.settings.text("purpose")
            draft["options"] = isOriginal ? share?.settings["options"] ?? .object([:]) : .object([:])
            if new == .external { draft["path"] = .string("EXTERNAL") }
            else if purpose == .external { draft["path"] = share?.settings["path"] == .string("EXTERNAL") ? .string("") : share?.settings["path"] ?? .string("") }
            draft["purpose"] = .string(new.rawValue)
        })
    }
}

private struct OptionRow: View {
    let option: SMBPurpose.Option
    @Binding var options: Draft
    private static let gib: Int64 = 1 << 30

    var body: some View {
        switch option.kind {
        case .toggle: Toggle(option.title, isOn: $options.bool(option.key))
        case .text:
            LabeledContent(option.title) {
                TextField("Automatic", text: $options.text(option.key, emptyAsNull: true))
                    .multilineTextAlignment(.trailing).autocorrectionDisabled().textInputAutocapitalization(.never)
            }
        case .number(let unit):
            LabeledContent("\(option.title) (\(unit))") {
                TextField(option.key == "grace_period" ? "900" : "None", value: $options.number(option.key), format: .number)
                    .multilineTextAlignment(.trailing).keyboardType(.numberPad)
            }
        case .bytes:
            LabeledContent("\(option.title) (GiB)") {
                TextField("None", value: Binding<Int?>(
                    get: { options[option.key].int.flatMap { $0 == 0 ? nil : Int($0 / Self.gib) } },
                    set: { options[option.key] = .int(Int64(min($0 ?? 0, 102_400)) * Self.gib) }), format: .number)
                    .multilineTextAlignment(.trailing).keyboardType(.numberPad)
            }
        default: EmptyView()
        }
    }
}

// MARK: - Share access

private struct SMBAccessForm: View {
    let share: String
    @State private var entries: [SMBAccess] = []
    @State private var original: [SMBAccess]?
    @State private var accounts: [SMBAccount] = []
    @State private var problem: String?

    var body: some View {
        ServerForm(title: "Share Access", submitLabel: "Save", shownFields: [],
                   canSubmit: original != nil && entries != original && entries.allSatisfy { $0.level != nil }, isLong: true) {
            try await TrueNASNetworkManager.shared.setSMBAccess(share: share, entries)
            Notices.shared.show("Access saved")
        } fields: { _ in
            if let problem {
                Section { Text(problem).foregroundStyle(.red) }
            } else if original == nil {
                Section { ProgressView() }
            } else {
                Section {
                    ForEach($entries) { $entry in
                        VStack(alignment: .leading) {
                            Picker(selection: $entry.level) {
                                if entry.level == nil { Text("Custom").tag(SMBAccess.Level?.none) }
                                ForEach(SMBAccess.Level.allCases) { Text($0.title).tag(Optional($0)) }
                            } label: { Label(entry.name, systemImage: entry.icon) }
                            Toggle("Deny", isOn: $entry.isDenied).font(.callout).foregroundStyle(entry.isDenied ? .red : .secondary)
                        }
                    }
                    .onDelete { entries.remove(atOffsets: $0) }
                    Menu("Add", systemImage: "plus") {
                        if !entries.contains(where: { $0.who == SMBAccess.everyone.who }) { Button("Everyone", systemImage: "globe") { entries.append(.everyone) } }
                        ForEach(accounts.filter { account in !entries.contains { $0.name == account.name } }) { account in
                            Button(account.name, systemImage: account.isGroup ? "person.2" : "person") { entries.append(SMBAccess(account)) }
                        }
                    }
                } footer: {
                    Text(entries.isEmpty
                         ? "With no entries the server gives everyone full control."
                         : "This applies on top of the folder\u{2019}s own permissions: people need both. Swipe an entry to remove it.")
                }
            }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            do {
                entries = try await network.fetchSMBAccess(share: share)
                original = entries
                accounts = (try? await network.fetchSMBAccounts()) ?? []
            } catch { problem = error.localizedDescription }
        }
    }
}

// MARK: - Sessions

struct SMBSessionsView: View {
    @State private var sessions: [SMBSession] = []
    @State private var failures = LoadFailures()

    var body: some View {
        ListState(isEmpty: sessions.isEmpty, failures: failures, sections: ["sessions"],
                  empty: EmptyText("Nobody Is Connected", icon: "person.2.slash", detail: "People using SMB shares appear here."),
                  refresh: load) {
            List(sessions) { session in
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.user).font(.body.weight(.medium))
                    Text([session.machine, session.dialect, session.isEncrypted ? "encrypted" : "not encrypted"].filter { !$0.isEmpty }.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary)
                    if !session.shares.isEmpty { Text(session.shares.joined(separator: ", ")).font(.caption).foregroundStyle(.tint) }
                }
            }
        }
        .navigationTitle("SMB Sessions")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .task { await load() }
    }

    private func load() async {
        if let value = failures.value("sessions", await attempt { try await TrueNASNetworkManager.shared.fetchSMBSessions() }) { sessions = value }
    }
}

// MARK: - Service settings

struct SMBServiceForm: View {
    @State private var draft = Draft()
    @State private var original: Draft?
    @State private var problem: String?
    @State private var addresses: [String] = []

    var body: some View {
        ServerForm(title: "SMB Settings", submitLabel: "Save",
                   shownFields: ["netbiosname", "workgroup", "description", "guest", "admin_group", "encryption"],
                   canSubmit: original.map { !draft.changes(from: $0).isEmpty } ?? false, isLong: true) {
            guard let original else { return }
            try await TrueNASNetworkManager.shared.updateConfig("smb.update", draft.changes(from: original))
            Notices.shared.show("SMB settings saved")
        } fields: { errors in
            if let problem {
                Section { Text(problem).foregroundStyle(.red) }
            } else if original == nil {
                Section { ProgressView() }
            } else {
                Section {
                    field("Server name", "netbiosname", errors)
                    field("Workgroup", "workgroup", errors)
                    field("Description", "description", errors)
                }
                StringListSection(title: "Other Names", prompt: "Name", items: $draft.strings("netbiosalias"))
                Section {
                    if draft.has("minimum_protocol") {
                        Picker("Oldest protocol", selection: $draft.text("minimum_protocol")) {
                            Text("SMB 1 (insecure)").tag("SMB1"); Text("SMB 2").tag("SMB2"); Text("SMB 3").tag("SMB3")
                        }
                    } else {
                        Toggle("Allow SMB 1 (insecure)", isOn: $draft.bool("enable_smb1"))
                    }
                    ValidatedField(key: "encryption", errors: errors) {
                        Picker("Encryption", selection: $draft.text("encryption")) {
                            Text("Default").tag("DEFAULT"); Text("If the client asks").tag("NEGOTIATE")
                            Text("If the client can").tag("DESIRED"); Text("Required").tag("REQUIRED")
                        }
                    }
                    Toggle("NTLMv1 sign-in (insecure)", isOn: $draft.bool("ntlmv1_auth"))
                } header: { Text("Security") }
                Section {
                    Toggle("Apple extensions", isOn: $draft.bool("aapl_extensions"))
                    Toggle("Multichannel", isOn: $draft.bool("multichannel"))
                    Toggle("Local master browser", isOn: $draft.bool("localmaster"))
                } footer: { Text("Time Machine and Final Cut Pro shares need the Apple extensions.") }
                Section("Accounts") {
                    field("Guest account", "guest", errors)
                    field("Administrators group", "admin_group", errors, emptyAsNull: true)
                }
                if !addresses.isEmpty {
                    Section {
                        ForEach(addresses, id: \.self) { address in
                            Toggle(address, isOn: Binding(get: { draft.strings("bindip").contains(address) }, set: { on in
                                draft["bindip"] = .array((draft.strings("bindip").filter { $0 != address } + (on ? [address] : [])).map(JSONValue.string))
                            }))
                        }
                    } header: { Text("Addresses") } footer: { Text("SMB answers on every address when none is chosen.") }
                }
            }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            do {
                draft = try await network.fetchDraft("smb.config")
                original = draft
                addresses = ((try? await network.fetchDraft("smb.bindip_choices"))?.values.keys.sorted() ?? [])
            } catch { problem = error.localizedDescription }
        }
    }

    private func field(_ title: String, _ key: String, _ errors: FormErrors, emptyAsNull: Bool = false) -> some View {
        ValidatedField(key: key, errors: errors) {
            LabeledContent(title) {
                TextField("None", text: $draft.text(key, emptyAsNull: emptyAsNull))
                    .multilineTextAlignment(.trailing).autocorrectionDisabled().textInputAutocapitalization(.never)
            }
        }
    }
}
