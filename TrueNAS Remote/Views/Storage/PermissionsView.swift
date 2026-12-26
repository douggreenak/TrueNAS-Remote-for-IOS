import SwiftUI

/// Owner and access list of a dataset's top folder.
struct PermissionsView: View {
    let dataset: String
    @State private var acl: FileACL?
    @State private var presets: [ACLPreset] = []
    @State private var failures = LoadFailures()
    @State private var form: Sheet?
    @State private var isPreparing = false
    @State private var errorMessage: String?

    private enum Sheet: Identifiable {
        case unix(FileACL), list(FileACL, preset: String?)
        var id: String {
            switch self {
            case .unix: "unix"
            case .list(_, let preset): "list" + (preset ?? "")
            }
        }
    }

    private var path: String { "/mnt/" + dataset }
    /// The server refuses to change the top folder of a pool.
    private var isPoolRoot: Bool { !dataset.contains("/") }

    var body: some View {
        ListState(isEmpty: acl == nil, failures: failures, sections: ["permissions"],
                  empty: EmptyText("No Permissions", icon: "lock.shield", detail: "The server sent no permissions for this folder."),
                  refresh: { await load() }) {
            if let acl { list(acl) }
        }
        .navigationTitle("Permissions")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .task { await load() }
        .sheet(item: $form) { sheet in
            switch sheet {
            case .unix(let acl): UnixPermissionsForm(path: path, acl: acl) { await load() }
            case .list(let acl, let preset): ACLForm(path: path, acl: acl, preset: preset) { await load() }
            }
        }
        .accessNotice("filesystem.setacl")
        .loadFailures(failures, shownInPlace: ["permissions"])
        .errorAlert($errorMessage)
    }

    private func list(_ acl: FileACL) -> some View {
        List {
            Section {
                LabeledContent("Owner", value: acl.user)
                LabeledContent("Group", value: acl.group)
                LabeledContent("Type", value: acl.isTrivial ? "Unix permissions" : acl.kind == .nfs4 ? "NFSv4 access list" : "POSIX access list")
            } footer: { Text(path) }

            if acl.isTrivial {
                Section("Access") {
                    LabeledContent("Owner", value: acl.mode.words(for: 0))
                    LabeledContent("Group", value: acl.mode.words(for: 1))
                    LabeledContent("Everyone Else", value: acl.mode.words(for: 2))
                }
            } else {
                Section("Access List") { ForEach(acl.entries) { ACLEntryRow(entry: $0, kind: acl.kind) } }
            }

            Section {
                if !acl.isTrivial {
                    Button("Edit Access List", systemImage: "list.bullet") { form = .list(acl, preset: nil) }
                        .requires("filesystem.setacl")
                }
                Button(acl.isTrivial ? "Edit Unix Permissions" : "Replace with Unix Permissions", systemImage: "person.2") { form = .unix(acl) }
                    .requires("filesystem.setperm")
                if !presets.isEmpty {
                    Menu {
                        ForEach(presets) { preset in
                            Button(preset.title) {
                                var draft = acl
                                draft.entries = preset.entries
                                form = .list(draft, preset: preset.title)
                            }
                        }
                    } label: { Label("Start from a Preset", systemImage: "wand.and.stars") }
                    .requires("filesystem.setacl")
                }
            } footer: {
                if isPoolRoot { Text("The server does not allow changes to the top folder of a pool. Change a dataset inside it instead.") }
            }
            .disabled(isPoolRoot)
        }
        .listStyle(.insetGrouped)
        .tightTop()
    }

    private func load() async {
        let network = TrueNASNetworkManager.shared
        async let found = attempt { try await network.fetchACLPresets(path: path) }
        if let value = failures.value("permissions", await attempt { try await network.fetchACL(path: path) }) { acl = value }
        // Without presets the list can still be edited by hand.
        if let value = failures.extra("the presets", await found) { presets = value }
    }
}

private struct ACLEntryRow: View {
    let entry: ACLEntry
    let kind: FileACL.Kind

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(entry.isDeny ? .red : .blue).frame(minWidth: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title).font(.body.weight(.medium))
                Text((entry.isDeny ? "Deny: " : "") + entry.summary).font(.caption).foregroundStyle(entry.isDeny ? .red : .secondary)
                if kind == .posix ? entry.isDefault : !entry.isInherited {
                    Text(kind == .posix ? "For new items inside" : "This folder only").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch entry.tag {
        case "USER", "owner@", "USER_OBJ": "person"
        case "GROUP", "group@", "GROUP_OBJ": "person.2"
        case "MASK": "theatermasks"
        default: "globe"
        }
    }
}

// MARK: - Shared parts of the forms

private struct OwnerFields: View {
    @Binding var user: String
    @Binding var group: String
    let errors: FormErrors

    var body: some View {
        Section("Owner") {
            ValidatedField(key: "user", errors: errors) { field("User", $user, "permissionUser") }
            ValidatedField(key: "group", errors: errors) { field("Group", $group, "permissionGroup") }
        }
    }

    private func field(_ title: String, _ text: Binding<String>, _ identifier: String) -> some View {
        LabeledContent(title) {
            TextField(title, text: text)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier(identifier)
        }
    }
}

private struct ScopeFields: View {
    @Binding var scope: PermissionScope

    var body: some View {
        Section {
            Toggle("Apply to everything inside", isOn: $scope.recursive)
            if scope.recursive { Toggle("Include datasets below", isOn: $scope.childDatasets) }
        } footer: {
            Text(scope.effect).foregroundStyle(scope.recursive ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        }
    }
}

/// `nil` when unchanged, so that a recursive change leaves the owners of files alone.
private func changed(_ new: String, from old: String) -> String? {
    let new = new.trimmingCharacters(in: .whitespaces)
    return new == old ? nil : new
}

// MARK: - Unix permissions

private struct UnixPermissionsForm: View {
    let path: String
    let acl: FileACL
    let saved: () async -> Void
    @State private var mode: UnixMode
    @State private var user: String
    @State private var group: String
    @State private var scope = PermissionScope()

    init(path: String, acl: FileACL, saved: @escaping () async -> Void) {
        self.path = path
        self.acl = acl
        self.saved = saved
        _mode = State(initialValue: acl.mode)
        _user = State(initialValue: acl.user)
        _group = State(initialValue: acl.group)
    }

    var body: some View {
        ServerForm(title: "Unix Permissions", submitLabel: "Save", shownFields: ["user", "group", "mode"],
                   canSubmit: mode.bits & 0o777 != 0 && !user.isEmpty && !group.isEmpty, isLong: true) {
            let job = try await TrueNASNetworkManager.shared.setMode(
                path: path, mode: mode, user: changed(user, from: acl.user), group: changed(group, from: acl.group), scope: scope)
            try await JobCenter.shared.follow(job, title: "Permissions of \(path)")
            Notices.shared.show("Permissions saved")
            await saved()
        } fields: { errors in
            if !acl.isTrivial {
                Section { Label("This removes the access list with its \(acl.entries.count) entries.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            OwnerFields(user: $user, group: $group, errors: errors)
            Section {
                ValidatedField(key: "mode", errors: errors) {
                    Grid(horizontalSpacing: 8, verticalSpacing: 12) {
                        GridRow {
                            Text("")
                            ForEach(["Read", "Write", "Execute"], id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                        }
                        ForEach(Array(["Owner", "Group", "Others"].enumerated()), id: \.offset) { who, name in
                            GridRow {
                                Text(name).frame(maxWidth: .infinity, alignment: .leading)
                                ForEach(Array(["read", "write", "execute"].enumerated()), id: \.offset) { what, word in
                                    let isOn = mode[who, what]
                                    Button { mode[who, what].toggle() } label: {
                                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                            .font(.title2).foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                                            .frame(minWidth: 56, minHeight: 36)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(name) \(word)")
                                    .accessibilityAddTraits(isOn ? .isSelected : [])
                                }
                            }
                        }
                    }
                }
            } header: { Text("Access") } footer: { Text("Mode \(mode.octal). Opening a folder needs Execute as well as Read.") }
            ScopeFields(scope: $scope)
        }
    }
}

// MARK: - Access list

private struct ACLForm: View {
    let path: String
    let acl: FileACL
    let preset: String?
    let saved: () async -> Void
    @State private var entries: [ACLEntry]
    @State private var user: String
    @State private var group: String
    @State private var scope = PermissionScope()

    init(path: String, acl: FileACL, preset: String?, saved: @escaping () async -> Void) {
        self.path = path
        self.acl = acl
        self.preset = preset
        self.saved = saved
        _entries = State(initialValue: acl.entries)
        _user = State(initialValue: acl.user)
        _group = State(initialValue: acl.group)
    }

    private var isComplete: Bool {
        !entries.isEmpty && entries.allSatisfy { !$0.needsAccount || $0.accountID != nil || !($0.accountName ?? "").isEmpty }
    }

    var body: some View {
        ServerForm(title: preset ?? "Access List", submitLabel: "Save", shownFields: ["user", "group"],
                   canSubmit: isComplete && !user.isEmpty && !group.isEmpty, isLong: true) {
            let job = try await TrueNASNetworkManager.shared.setACL(
                path: path, kind: acl.kind, entries: entries,
                user: changed(user, from: acl.user), group: changed(group, from: acl.group), scope: scope)
            try await JobCenter.shared.follow(job, title: "Permissions of \(path)")
            Notices.shared.show("Permissions saved")
            await saved()
        } fields: { errors in
            OwnerFields(user: $user, group: $group, errors: errors)
            Section {
                ForEach($entries) { $entry in
                    NavigationLink { ACLEntryEditor(entry: $entry, kind: acl.kind) } label: { ACLEntryRow(entry: entry, kind: acl.kind) }
                }
                .onDelete { entries.remove(atOffsets: $0) }
                RowMenu("Add Entry", systemImage: "plus") {
                    ForEach(newTags, id: \.self) { tag in Button(ACLEntry.title(of: tag)) { entries.append(new(tag)) } }
                }
            } header: { Text("Entries") } footer: { Text("Swipe an entry to remove it. Make sure you keep access for yourself.") }
            ScopeFields(scope: $scope)
        }
    }

    private var newTags: [String] {
        acl.kind == .nfs4 ? ["USER", "GROUP", "owner@", "group@", "everyone@"] : ["USER", "GROUP", "USER_OBJ", "GROUP_OBJ", "OTHER", "MASK"]
    }

    private func new(_ tag: String) -> ACLEntry {
        ACLEntry(tag: tag, permissions: acl.kind == .nfs4 ? .basic("READ") : .detailed(["READ": true, "WRITE": false, "EXECUTE": true]))
    }
}

private struct ACLEntryEditor: View {
    @Binding var entry: ACLEntry
    let kind: FileACL.Kind

    var body: some View {
        Form {
            Section {
                LabeledContent("Applies to", value: ACLEntry.title(of: entry.tag))
                if entry.needsAccount {
                    TextField(entry.tag == "USER" ? "User name" : "Group name", text: Binding(
                        get: { entry.accountName ?? entry.accountID.map(String.init) ?? "" },
                        set: {
                            // A number stands for an account the server has no name for.
                            entry.accountID = Int($0)
                            entry.accountName = Int($0) == nil ? $0 : nil
                        }))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("entryAccount")
                }
                if kind == .nfs4 {
                    Picker("Type", selection: $entry.isDeny) {
                        Text("Allow").tag(false)
                        Text("Deny").tag(true)
                    }
                } else {
                    Toggle("For new items inside", isOn: $entry.isDefault)
                }
            }
            Section("Permissions") {
                switch entry.permissions {
                case .basic(let name):
                    Picker("Access", selection: Binding(get: { name }, set: { entry.permissions = .basic($0) })) {
                        ForEach(ACLEntry.basicPermissions, id: \.self) { Text(ACLEntry.title(ofPermission: $0)).tag($0) }
                    }
                case .detailed(let all):
                    let names = kind == .posix ? ACLEntry.posixPermissions : all.keys.sorted()
                    ForEach(names, id: \.self) { name in
                        Toggle(ACLEntry.title(ofPermission: name), isOn: Binding(
                            get: { all[name] ?? false },
                            set: { var new = all; new[name] = $0; entry.permissions = .detailed(new) }))
                    }
                    if kind == .nfs4 { Button("Use Simple Permissions") { entry.permissions = .basic("READ") } }
                }
            }
            if kind == .nfs4 {
                Section("New Items Inside") {
                    switch entry.flags {
                    case .basic(let name):
                        Toggle("Pass on this entry", isOn: Binding(get: { name == "INHERIT" },
                                                                   set: { entry.flags = .basic($0 ? "INHERIT" : "NOINHERIT") }))
                    case .detailed(let all):
                        ForEach(all.keys.sorted(), id: \.self) { name in
                            Toggle(ACLEntry.title(ofPermission: name), isOn: Binding(
                                get: { all[name] ?? false },
                                set: { var new = all; new[name] = $0; entry.flags = .detailed(new) }))
                        }
                    }
                }
            }
        }
        .tightTop()
        .navigationTitle(entry.title)
        .toolbarTitleDisplayMode(.inline)
    }
}
