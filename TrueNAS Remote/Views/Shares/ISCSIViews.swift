import SwiftUI

// MARK: - The kinds of objects

extension ObjectType {
    static let iscsiPortal = ObjectType(
        service: "iscsi.portal", name: "Portal", plural: "Portals", icon: "network",
        explanation: "The addresses targets can be reached at.", shownFields: ["comment", "listen"],
        blank: Draft(["listen": .array([.object(["ip": .string("0.0.0.0")])]), "comment": .string("")]),
        title: { portal in
            let addresses = (portal["listen"].array ?? []).compactMap { $0.object?["ip"]?.string }
            return addresses == ["0.0.0.0"] ? "Every IPv4 address" : addresses.joined(separator: ", ")
        },
        detail: { ["Portal \($0.text("tag"))", $0.text("comment")].filter { !$0.isEmpty }.joined(separator: ", ") },
        isValid: { !($0["listen"].array ?? []).isEmpty },
        prepare: { portal in
            // The port is reported but belongs to the service's settings.
            guard let listen = portal["listen"].array else { return portal }
            var portal = portal
            portal["listen"] = .array(listen.map { .object(["ip": $0.object?["ip"] ?? .null]) })
            return portal
        },
        deletionEffects: { _ in ["Targets can no longer be reached through it."] })

    static let iscsiInitiator = ObjectType(
        service: "iscsi.initiator", name: "Initiator Group", plural: "Initiator Groups", icon: "desktopcomputer",
        explanation: "Which computers may connect, by their iSCSI name.", shownFields: ["comment"],
        blank: Draft(["initiators": .array([]), "comment": .string("")]),
        title: { $0.text("comment").isEmpty ? "Group \($0.text("id"))" : $0.text("comment") },
        detail: { $0.strings("initiators").isEmpty ? "Everyone" : $0.strings("initiators").joined(separator: "\n") },
        deletionEffects: { _ in ["Targets that use the group no longer limit who may connect with it."] })

    static let iscsiAuth = ObjectType(
        service: "iscsi.auth", name: "CHAP Account", plural: "CHAP Accounts", icon: "key",
        explanation: "Targets refer to accounts by group number. Passwords have 12 to 16 characters.",
        shownFields: ["tag", "user", "secret", "peeruser", "peersecret"],
        blank: Draft(["tag": .int(1), "user": .string(""), "secret": .string(""), "peeruser": .string(""), "peersecret": .string(""),
                      "discovery_auth": .string("NONE")]),
        title: { $0.text("user") },
        detail: { "Group \($0.text("tag"))" + ($0.text("peeruser").isEmpty ? "" : ", mutual with \($0.text("peeruser"))") },
        isValid: { $0["tag"].int != nil && !$0.text("user").isEmpty && !$0.text("secret").isEmpty },
        deletionEffects: { _ in ["Computers that sign in with it can no longer connect."] })

    static let iscsiTarget = ObjectType(
        service: "iscsi.target", name: "Target", plural: "Targets", icon: "externaldrive.connected.to.line.below",
        shownFields: ["name", "alias"],
        blank: Draft(["name": .string(""), "alias": .null, "mode": .string("ISCSI"), "groups": .array([]), "auth_networks": .array([])]),
        title: { $0.text("name") }, isValid: { !$0.text("name").isEmpty && ($0["groups"].array ?? []).allSatisfy { $0.object?["portal"]?.int != nil } })

    static let iscsiExtent = ObjectType(
        service: "iscsi.extent", name: "Extent", plural: "Extents", icon: "internaldrive",
        shownFields: ["name", "disk", "path", "filesize", "comment", "serial", "avail_threshold"],
        blank: Draft(["name": .string(""), "type": .string("DISK"), "disk": .null, "blocksize": .int(512), "rpm": .string("SSD"),
                      "ro": .bool(false), "enabled": .bool(true), "comment": .string(""), "insecure_tpc": .bool(true)]),
        title: { $0.text("name") },
        isValid: { extent in
            !extent.text("name").isEmpty && (extent.text("type") == "FILE" ? extent.text("path").hasPrefix("/mnt/") : !extent.text("disk").isEmpty)
        },
        prepare: { extent in
            // A volume reports its path too, which the server takes only for files.
            var extent = extent
            if extent.text("type") == "DISK" { extent.values["path"] = nil; extent.values["filesize"] = nil }
            return extent
        })
}

// MARK: - Fields

struct ISCSIPortalFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var addresses: [String] = []

    var body: some View {
        let chosen = Binding<[String]>(
            get: { (draft["listen"].array ?? []).compactMap { $0.object?["ip"]?.string } },
            set: { draft["listen"] = .array($0.map { .object(["ip": .string($0)]) }) })
        let all = addresses + chosen.wrappedValue.filter { !addresses.contains($0) }
        Section {
            ValidatedField(key: "comment", errors: errors) { TextField("Comment", text: $draft.text("comment")) }
        }
        Section {
            ChoiceToggles(choices: all.map { ($0, $0 == "0.0.0.0" ? "Every IPv4 address" : $0 == "::" ? "Every IPv6 address" : $0) }, chosen: chosen)
            ValidatedField(key: "listen", errors: errors) { EmptyView() }
        } header: { Text("Addresses") } footer: { Text("Each address can belong to one portal only.") }
        .task { addresses = (try? await TrueNASNetworkManager.shared.fetchDraft("iscsi.portal.listen_ip_choices"))?.values.keys.sorted() ?? [] }
    }
}

struct ISCSIInitiatorFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    var body: some View {
        Section { ValidatedField(key: "comment", errors: errors) { TextField("Name", text: $draft.text("comment")) } }
        StringListSection(title: "Initiators", prompt: "iqn.1991-05.com.example:pc", footer: "With none, every computer may connect.",
                          items: $draft.strings("initiators"))
    }
}

struct ISCSIAuthFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    var body: some View {
        Section {
            NumberSetting(title: "Group", key: "tag", draft: $draft, errors: errors, prompt: "1")
            TextSetting(title: "User", key: "user", draft: $draft, errors: errors, prompt: "Required")
            ValidatedField(key: "secret", errors: errors) { SecureField("Password", text: $draft.text("secret")).textContentType(.newPassword) }
        }
        Section {
            TextSetting(title: "User", key: "peeruser", draft: $draft, errors: errors)
            ValidatedField(key: "peersecret", errors: errors) { SecureField("Password", text: $draft.text("peersecret")).textContentType(.newPassword) }
        } header: { Text("Mutual CHAP (optional)") } footer: { Text("The server signs in to the computer with these. The two passwords must differ.") }
        Section {
            Picker("Use for discovery", selection: $draft.text("discovery_auth")) { ISCSIAuthMethodOptions() }
        } footer: { Text("Asks for this account before listing targets.") }
    }
}

private struct ISCSIAuthMethodOptions: View {
    var body: some View {
        Text("No sign-in").tag("NONE")
        Text("CHAP").tag("CHAP")
        Text("Mutual CHAP").tag("CHAP_MUTUAL")
    }
}

struct ISCSITargetFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    let vm: SharesViewModel

    var body: some View {
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            TextSetting(title: "Alias", key: "alias", draft: $draft, errors: errors, emptyAsNull: true)
        } footer: { Text("Lowercase letters, digits, dots, dashes and colons.") }
        ForEach(groups.indices, id: \.self) { index in
            Section {
                ReferencePicker(title: "Portal", key: "portal", draft: group(index), options: vm.iscsiPortals.compactMap(Self.option(.iscsiPortal)))
                ReferencePicker(title: "Initiators", key: "initiator", draft: group(index),
                                options: vm.iscsiInitiators.compactMap(Self.option(.iscsiInitiator)), none: "Everyone")
                Picker("Sign-in", selection: group(index).text("authmethod")) { ISCSIAuthMethodOptions() }
                if group(index).wrappedValue.text("authmethod") != "NONE" {
                    let tags = Set(vm.iscsiAuths.compactMap { $0["tag"].int }).sorted()
                    ReferencePicker(title: "CHAP group", key: "auth", draft: group(index), options: tags.map { tag in
                        (tag, "\(tag): " + vm.iscsiAuths.filter { $0["tag"].int == tag }.map { $0.text("user") }.joined(separator: ", "))
                    })
                }
                DestructiveRow("Remove", systemImage: "minus.circle") { var all = groups; all.remove(at: index); draft["groups"] = .array(all) }
            } header: { Text(groups.count > 1 ? "Access \(index + 1)" : "Access") }
        }
        Section {
            Button("Add Access", systemImage: "plus") {
                draft["groups"] = .array(groups + [.object(["portal": vm.iscsiPortals.first?["id"] ?? .null, "initiator": .null,
                                                            "authmethod": .string("NONE"), "auth": .null])])
            }
            .disabled(vm.iscsiPortals.isEmpty)
        } footer: { Text(vm.iscsiPortals.isEmpty ? "Add a portal first." : "A target without access cannot be reached.") }
        StringListSection(title: "Allowed Networks", prompt: "192.0.2.0/24", footer: "With none, every network may connect.",
                          items: $draft.strings("auth_networks"))
    }

    private var groups: [JSONValue] { draft["groups"].array ?? [] }
    private func group(_ index: Int) -> Binding<Draft> {
        Binding(get: { index < groups.count ? Draft(groups[index].object ?? [:]) : Draft() }, set: { new in
            guard index < groups.count else { return }
            var new = new
            if new.text("authmethod") == "NONE" { new["auth"] = .null }
            var all = groups
            all[index] = .object(new.values)
            draft["groups"] = .array(all)
        })
    }
    static func option(_ type: ObjectType) -> (Draft) -> (id: Int64, title: String)? {
        { object in object["id"].int.map { ($0, type.title(object)) } }
    }
}

struct ISCSIExtentFields: View {
    @Binding var draft: Draft
    let errors: FormErrors
    @State private var volumes: [String] = []

    var body: some View {
        Section {
            TextSetting(title: "Name", key: "name", draft: $draft, errors: errors, prompt: "Required")
            ValidatedField(key: "comment", errors: errors) { TextField("Comment", text: $draft.text("comment")) }
            Toggle("Enabled", isOn: $draft.bool("enabled"))
            Toggle("Read-only", isOn: $draft.bool("ro"))
        }
        Section {
            Picker("Stored in", selection: $draft.text("type")) { Text("Zvol").tag("DISK"); Text("File").tag("FILE") }
            if draft.text("type") == "FILE" {
                ValidatedField(key: "path", errors: errors) { FolderField(title: "/mnt/pool/file", path: $draft.text("path")) }
                ValidatedField(key: "filesize", errors: errors) {
                    LabeledContent("Size (GiB)") {
                        TextField("Existing file", value: gibibytes, format: .number).multilineTextAlignment(.trailing).keyboardType(.numberPad)
                    }
                }
            } else {
                ValidatedField(key: "disk", errors: errors) {
                    let current = draft.text("disk")
                    Picker("Zvol", selection: $draft.text("disk")) {
                        if current.isEmpty { Text("Choose").tag("") }
                        ForEach(volumes + (current.isEmpty || volumes.contains(current) ? [] : [current]), id: \.self) {
                            Text($0.replacingOccurrences(of: "zvol/", with: "")).tag($0)
                        }
                    }
                }
            }
        } footer: { Text(draft.text("type") == "FILE" ? "Add a file name to the folder. A file can be enlarged but not shrunk." : "Create a zvol under Datasets first if none is listed.") }
        Section {
            Picker("Block size", selection: $draft.number("blocksize")) { ForEach([512, 1024, 2048, 4096], id: \.self) { Text("\($0)").tag(Optional($0)) } }
            Picker("Appears as", selection: $draft.text("rpm")) {
                Text("SSD").tag("SSD")
                ForEach(["5400", "7200", "10000", "15000"], id: \.self) { Text("\($0) rpm disk").tag($0) }
                Text("Unknown").tag("UNKNOWN")
            }
            TextSetting(title: "Serial", key: "serial", draft: $draft, errors: errors, prompt: "Automatic", emptyAsNull: true)
            NumberSetting(title: "Warn when full (%)", key: "avail_threshold", draft: $draft, errors: errors, prompt: "Never")
            Toggle("Xen compatibility", isOn: $draft.bool("xen"))
        } header: { Text("Advanced") } footer: { Text("Changing the block size of an extent in use makes its data unreadable to clients.") }
        .task { volumes = (try? await TrueNASNetworkManager.shared.fetchDraft("iscsi.extent.disk_choices"))?.values.keys.sorted() ?? [] }
    }

    /// The server reports the size as text.
    private var gibibytes: Binding<Int?> {
        Binding(get: { Int64(draft.text("filesize")).flatMap { $0 == 0 ? nil : Int($0 >> 30) } },
                set: { draft["filesize"] = .int(Int64($0 ?? 0) << 30) })
    }
}

// MARK: - Detail pages

struct ISCSITargetDetailView: View {
    let id: Int
    @Environment(SharesViewModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var pending: PendingAction?

    private var target: ISCSITarget? { vm.iscsiTargets.first { $0.id == id } }
    private var links: [Draft] { vm.iscsiLinks.filter { $0["target"].int == Int64(id) }.sorted { ($0["lunid"].int ?? 0) < ($1["lunid"].int ?? 0) } }

    var body: some View {
        List {
            if let target {
                Section {
                    LabeledContent("Alias", value: target.alias.isEmpty ? "None" : target.alias)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Full name")
                        Text("\(vm.iscsiBaseName):\(target.name)").font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                Section("Access") {
                    let groups = (target.settings["groups"].array ?? []).map { Draft($0.object ?? [:]) }
                    if groups.isEmpty { Text("Cannot be reached yet").foregroundStyle(.orange) }
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(name(of: group["portal"], in: vm.iscsiPortals, .iscsiPortal) ?? "Missing portal")
                            Text([name(of: group["initiator"], in: vm.iscsiInitiators, .iscsiInitiator) ?? "Everyone",
                                  group.text("authmethod") == "NONE" ? "no sign-in" : group.text("authmethod") == "CHAP" ? "CHAP" : "mutual CHAP"].joined(separator: ", "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    ForEach(links, id: \.["id"].int) { link in
                        LabeledContent("LUN \(link.text("lunid"))", value: name(of: link["extent"], in: vm.iscsiExtents.map(\.settings), .iscsiExtent) ?? "Missing extent")
                            .swipeActions {
                                Button("Remove", systemImage: "minus.circle", role: .destructive) { confirmRemoval(of: link) }.requires("iscsi.targetextent.delete")
                            }
                    }
                    let linked = Set(vm.iscsiLinks.compactMap { $0["extent"].int })
                    let free = vm.iscsiExtents.filter { !linked.contains(Int64($0.id)) }
                    Menu("Add Extent", systemImage: "plus") {
                        ForEach(free) { extent in Button(extent.name) { add(extent) } }
                    }
                    .disabled(free.isEmpty)
                    .requires("iscsi.targetextent.create")
                } header: { Text("Disks It Offers") } footer: { Text(links.isEmpty ? "Clients see no disks until you add an extent." : "Swipe a disk to remove it.") }
                Section {
                    Button("Edit", systemImage: "pencil") { isEditing = true }.requires("iscsi.target.update")
                    DestructiveRow("Delete", systemImage: "trash") {
                        pending = PendingAction(title: "Delete Target", target: target.name,
                                                effects: ["Computers that use it lose their disks. The extents and their data stay."], button: "Delete Target") {
                            Task { await vm.delete("iscsi.target.delete", id: id, done: "\(target.name) deleted") }
                        }
                    }
                    .requires("iscsi.target.delete")
                }
            }
        }
        .listStyle(.insetGrouped)
        .tightTop()
        .navigationTitle(target?.name ?? "Target")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .accessNotice("iscsi.target.update")
        .confirmation($pending)
        .sheet(isPresented: $isEditing) {
            if let target {
                ObjectForm(type: .iscsiTarget, object: target.settings, saved: { await vm.refresh(force: true) }) { ISCSITargetFields(draft: $0, errors: $1, vm: vm) }
            }
        }
        .errorAlert(Bindable(vm).errorMessage)
        .onChange(of: target == nil) { _, isGone in if isGone { dismiss() } }
    }

    private func name(of id: JSONValue, in all: [Draft], _ type: ObjectType) -> String? {
        id.int.flatMap { id in all.first { $0["id"].int == id } }.map(type.title)
    }

    private func add(_ extent: ISCSIExtent) {
        Task {
            do { try await vm.save("iscsi.targetextent", id: nil, Draft(["target": .int(Int64(id)), "extent": .int(Int64(extent.id)), "lunid": .null])) }
            catch { vm.errorMessage = error.localizedDescription }
        }
    }

    private func confirmRemoval(of link: Draft) {
        guard let id = link["id"].int else { return }
        pending = PendingAction(title: "Remove Disk", target: "LUN \(link.text("lunid"))",
                                effects: ["Computers that use the target lose this disk. The extent and its data stay."], button: "Remove") {
            Task { await vm.delete("iscsi.targetextent.delete", id: Int(id), done: "Disk removed") }
        }
    }
}

struct ISCSIExtentDetailView: View {
    let id: Int
    @Environment(SharesViewModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var pending: PendingAction?

    private var extent: ISCSIExtent? { vm.iscsiExtents.first { $0.id == id } }

    var body: some View {
        List {
            if let extent {
                Section {
                    LabeledContent("Status", value: extent.settings.bool("locked") ? "Dataset is locked" : extent.enabled ? "Enabled" : "Disabled")
                    LabeledContent("Stored in", value: extent.type == "FILE" ? "File" : "Zvol")
                    LabeledContent("Location") { Text(extent.path.replacingOccurrences(of: "zvol/", with: "")).font(.callout.monospaced()) }
                    if extent.size > 0 { LabeledContent("Size", value: extent.formattedSize) }
                    LabeledContent("Block size", value: extent.settings.text("blocksize"))
                    LabeledContent("Read-only", value: extent.settings.bool("ro") ? "Yes" : "No")
                    if !extent.settings.text("comment").isEmpty { LabeledContent("Comment", value: extent.settings.text("comment")) }
                }
                Section("Offered By") {
                    let targets = vm.iscsiLinks.filter { $0["extent"].int == Int64(id) }
                        .compactMap { link in vm.iscsiTargets.first { Int64($0.id) == link["target"].int }?.name }
                    if targets.isEmpty { Text("No target").foregroundStyle(.secondary) }
                    ForEach(targets, id: \.self) { Text($0) }
                }
                Section {
                    Button("Edit", systemImage: "pencil") { isEditing = true }.requires("iscsi.extent.update")
                    DestructiveRow("Delete", systemImage: "trash") {
                        pending = PendingAction(title: "Delete Extent", target: extent.name,
                                                effects: ["Targets no longer offer it as a disk.", "Its \(extent.type == "FILE" ? "file" : "zvol") and data stay."],
                                                button: "Delete Extent") {
                            Task { await vm.delete("iscsi.extent.delete", id: id, done: "\(extent.name) deleted") }
                        }
                    }
                    .requires("iscsi.extent.delete")
                }
            }
        }
        .listStyle(.insetGrouped)
        .tightTop()
        .navigationTitle(extent?.name ?? "Extent")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .accessNotice("iscsi.extent.update")
        .confirmation($pending)
        .sheet(isPresented: $isEditing) {
            if let extent {
                ObjectForm(type: .iscsiExtent, object: extent.settings, saved: { await vm.refresh(force: true) }) { ISCSIExtentFields(draft: $0, errors: $1) }
            }
        }
        .errorAlert(Bindable(vm).errorMessage)
        .onChange(of: extent == nil) { _, isGone in if isGone { dismiss() } }
    }
}

// MARK: - Service

struct ISCSIServiceForm: View {
    var body: some View {
        ConfigForm(title: "iSCSI Settings", service: "iscsi.global", shownFields: ["basename", "listen_port", "pool_avail_threshold"]) { $draft, errors in
            Section {
                TextSetting(title: "Base name", key: "basename", draft: $draft, errors: errors)
                NumberSetting(title: "Port", key: "listen_port", draft: $draft, errors: errors, prompt: "3260")
                NumberSetting(title: "Warn when pool is full (%)", key: "pool_avail_threshold", draft: $draft, errors: errors, prompt: "Never")
                Toggle("iSER (RDMA)", isOn: $draft.bool("iser"))
            } footer: { Text("Changing the base name changes every target\u{2019}s full name, so clients must connect again.") }
            StringListSection(title: "iSNS Servers", prompt: "Name or address", items: $draft.strings("isns_servers"))
        }
    }
}

struct ISCSISessionsView: View {
    @State private var sessions: [Draft] = []
    @State private var failures = LoadFailures()

    var body: some View {
        ListState(isEmpty: sessions.isEmpty, failures: failures, sections: ["sessions"],
                  empty: EmptyText("Nothing Is Connected", icon: "desktopcomputer", detail: "Computers using a target appear here."), refresh: load) {
            List(Array(sessions.enumerated()), id: \.offset) { _, session in
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.text("initiator_alias").isEmpty ? session.text("initiator_addr") : session.text("initiator_alias")).font(.body.weight(.medium))
                    Text(session.text("initiator")).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Text(session.text("target").split(separator: ":").last.map(String.init) ?? "").font(.caption).foregroundStyle(.tint)
                }
            }
        }
        .tightTop()
        .navigationTitle("iSCSI Sessions")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .task { await load() }
    }

    private func load() async {
        if let value = failures.value("sessions", await attempt { try await TrueNASNetworkManager.shared.call(method: "iscsi.global.sessions", as: [Draft].self) }) { sessions = value }
    }
}

// MARK: - Guided setup

/// Makes everything a working target needs. If a step fails, trying again goes on from there.
struct ISCSISetupForm: View {
    let vm: SharesViewModel
    @State private var name = ""
    @State private var usesNewVolume = true
    @State private var parents: [String] = []
    @State private var parent = ""
    @State private var size: Int? = 100
    @State private var volumes: [String] = []
    @State private var volume = ""
    @State private var portal: Int64?
    @State private var initiators: [String] = []
    @State private var startsService = true
    @State private var done = ISCSISetup.Done()

    private var setup: ISCSISetup {
        ISCSISetup(name: name.trimmingCharacters(in: .whitespaces), volume: usesNewVolume ? .new(parent: parent, bytes: Int64(size ?? 0) << 30) : .existing(volume),
                   portal: portal, initiators: initiators, startsService: startsService)
    }

    var body: some View {
        ServerForm(title: "Set Up iSCSI", submitLabel: done.isStarted ? "Try Again" : "Create", shownFields: [], canSubmit: setup.isComplete, isLong: true) {
            let setup = setup
            var progress = done
            do { try await setup.run(&progress) }
            catch {
                done = progress
                await vm.refresh(force: true)
                throw error
            }
            Notices.shared.show("\(setup.name) is ready")
            await vm.refresh(force: true)
        } fields: { _ in
            if done.isStarted {
                Section { Text("Already created: \(done.summary). These stay if you cancel.").foregroundStyle(.orange) }
            }
            Section {
                TextField("Name", text: $name).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("setupName")
            } footer: { Text("For the target and its disk. Lowercase letters, digits, dots and dashes.") }
            Section("Disk") {
                Picker("Zvol", selection: $usesNewVolume) { Text("New").tag(true); Text("Existing").tag(false) }.pickerStyle(.segmented)
                if usesNewVolume {
                    Picker("Inside", selection: $parent) { ForEach(parents, id: \.self) { Text($0).tag($0) } }
                    LabeledContent("Size (GiB)") { TextField("100", value: $size, format: .number).multilineTextAlignment(.trailing).keyboardType(.numberPad) }
                } else {
                    Picker("Zvol", selection: $volume) {
                        if volume.isEmpty { Text("Choose").tag("") }
                        ForEach(volumes, id: \.self) { Text($0.replacingOccurrences(of: "zvol/", with: "")).tag($0) }
                    }
                }
            }
            .disabled(done.isStarted)
            Section("Network") {
                Picker("Portal", selection: $portal) {
                    Text("New, every IPv4 address").tag(Int64?.none)
                    ForEach(vm.iscsiPortals.compactMap(ISCSITargetFields.option(.iscsiPortal)), id: \.id) { Text($0.title).tag(Optional($0.id)) }
                }
            }
            StringListSection(title: "Computers Allowed", prompt: "iqn.1991-05.com.example:pc",
                              footer: "With none, every computer that can reach the server may use the disk. Two computers using it at once can destroy its data.",
                              items: $initiators)
            Section { Toggle("Start iSCSI now and on boot", isOn: $startsService) }
        }
        .task {
            portal = vm.iscsiPortals.first?["id"].int
            let network = TrueNASNetworkManager.shared
            volumes = (try? await network.fetchDraft("iscsi.extent.disk_choices"))?.values.keys.sorted() ?? []
            @MainActor func names(_ all: [Dataset]) -> [String] {
                var found: [String] = []
                for dataset in all where dataset.type == .filesystem {
                    if dataset.encryption.isLocked { continue }
                    found += [dataset.id] + names(dataset.children)
                }
                return found
            }
            parents = names((try? await network.fetchDatasets()) ?? [])
            if parent.isEmpty { parent = parents.first ?? "" }
        }
    }
}

struct ISCSISetup {
    enum Volume: Equatable { case new(parent: String, bytes: Int64), existing(String) }
    /// What earlier tries created.
    struct Done: Equatable {
        var volume: String?
        var extent: Int64?, portal: Int64?, initiator: Int64?, target: Int64?
        var isLinked = false

        var isStarted: Bool { !summary.isEmpty }
        var summary: String {
            [volume.map { "zvol \($0)" }, extent.map { _ in "extent" }, portal.map { _ in "portal" }, initiator.map { _ in "initiator group" },
             target.map { _ in "target" }].compactMap { $0 }.joined(separator: ", ")
        }
    }

    let name: String
    let volume: Volume
    let portal: Int64?
    let initiators: [String]
    let startsService: Bool

    var isComplete: Bool {
        guard name.wholeMatch(of: /[a-z0-9.\-]+/) != nil else { return false }
        return switch volume {
        case .new(let parent, let bytes): !parent.isEmpty && bytes > 0
        case .existing(let path): !path.isEmpty
        }
    }

    func run(_ done: inout Done) async throws {
        let network = TrueNASNetworkManager.shared
        let disk: String
        switch volume {
        case .existing(let path): disk = path
        case .new(let parent, let bytes):
            let volume = done.volume ?? "\(parent)/\(name)"
            if done.volume == nil {
                try await network.create("pool.dataset.create", Draft(["name": .string(volume), "type": .string("VOLUME"), "volsize": .int(bytes), "sparse": .bool(false)]))
                done.volume = volume
            }
            disk = "zvol/\(volume)"
        }
        if done.extent == nil {
            done.extent = try await network.createReturningID("iscsi.extent.create", Draft(["name": .string(name), "type": .string("DISK"), "disk": .string(disk)]))
        }
        if portal == nil, done.portal == nil {
            done.portal = try await network.createReturningID("iscsi.portal.create", Draft(["listen": .array([.object(["ip": .string("0.0.0.0")])]), "comment": .string(name)]))
        }
        if !initiators.isEmpty, done.initiator == nil {
            done.initiator = try await network.createReturningID("iscsi.initiator.create", Draft(["initiators": .array(initiators.map(JSONValue.string)), "comment": .string(name)]))
        }
        if done.target == nil {
            let group: [String: JSONValue] = ["portal": (portal ?? done.portal).map(JSONValue.int) ?? .null, "initiator": done.initiator.map(JSONValue.int) ?? .null,
                                              "authmethod": .string("NONE"), "auth": .null]
            done.target = try await network.createReturningID("iscsi.target.create", Draft(["name": .string(name), "groups": .array([.object(group)])]))
        }
        if !done.isLinked, let target = done.target, let extent = done.extent {
            try await network.create("iscsi.targetextent.create", Draft(["target": .int(target), "extent": .int(extent)]))
            done.isLinked = true
        }
        if startsService {
            try await network.send("service.update", ["iscsitarget", ["enable": true]])
            let job = try await network.controlService(name: "iscsitarget", action: "start")
            try await JobCenter.shared.follow(job, title: "Start iSCSI")
        }
    }
}
