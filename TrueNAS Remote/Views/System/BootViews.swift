import SwiftUI

/// The installed versions of TrueNAS, one of which starts next.
struct BootEnvironmentsView: View {
    @Environment(SystemViewModel.self) private var vm
    @State private var pending: PendingAction?
    @State private var cloning: BootEnvironment?
    @State private var problem: String?

    var body: some View {
        ItemList(items: vm.bootEnvironments, failures: vm.failures, section: "boot environments",
                 empty: EmptyText("No Boot Environments", icon: "externaldrive.badge.timemachine", detail: "No boot environments found."),
                 searchText: { [$0.name] },
                 sorts: [.newest("Newest") { $0.created }, .text("Name") { $0.name }, .largest("Size") { $0.size }],
                 refresh: { await vm.refresh(force: true) }) { row($0) }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                NavigationLink { BootPoolView() } label: { Label("Boot Disks", systemImage: "internaldrive").frame(maxWidth: .infinity).padding(12) }.background(.bar)
            }
            .confirmation($pending)
            .sheet(item: $cloning) { CloneForm(source: $0) { await vm.refresh(force: true) } }
            .errorAlert($problem)
    }

    private func row(_ env: BootEnvironment) -> some View {
        HStack(spacing: 10) {
            Image(systemName: env.isNext ? "star.fill" : "star").foregroundStyle(env.isNext ? .yellow : .secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                WrappingRow(spacing: 6) {
                    Text(env.name).font(.body.weight(.medium))
                    if env.isRunning { tag("Running", .green) }
                    if env.isNext && !env.isRunning { tag("Next", .blue) }
                    if env.keepForever { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.orange).accessibilityLabel("Kept") }
                }
                WrappingRow(spacing: 10) {
                    InlineLabel(env.formattedDate, systemImage: "calendar")
                    InlineLabel(env.formattedSize, systemImage: "internaldrive")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Menu("Actions for \(env.name)", systemImage: "ellipsis.circle") {
                if !env.isNext && env.canActivate { Button("Use at Next Start", systemImage: "star") { confirmActivation(of: env) } }
                Button("Clone", systemImage: "plus.square.on.square") { cloning = env }
                Button(env.keepForever ? "Allow Automatic Deletion" : "Keep", systemImage: env.keepForever ? "lock.open" : "lock") {
                    act("boot.environment.keep", ["id": env.id, "value": !env.keepForever])
                }
                if !env.isRunning && !env.isNext {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        pending = PendingAction(title: "Delete Boot Environment", target: env.name, effects: ["You can no longer go back to this version."], button: "Delete") {
                            act("boot.environment.destroy", ["id": env.id])
                        }
                    }
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .requires("boot.environment.activate")
        }
        .padding(.vertical, 4)
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.bold()).foregroundStyle(color).padding(.horizontal, 6).padding(.vertical, 2).background(color.opacity(0.12), in: Capsule())
    }

    private func confirmActivation(of env: BootEnvironment) {
        pending = PendingAction(title: "Use at Next Start", target: env.name,
                                effects: ["The server starts from this boot environment at the next restart.", "Settings changed since it was created do not carry back."],
                                button: "Use at Next Start") { act("boot.environment.activate", ["id": env.id]) }
    }

    private func act(_ method: String, _ argument: [String: Any]) {
        Task {
            do { try await TrueNASNetworkManager.shared.send(method, [argument]) } catch { problem = error.localizedDescription }
            await vm.refresh(force: true)
        }
    }

    private struct CloneForm: View {
        let source: BootEnvironment
        let done: () async -> Void
        @State private var name = ""
        var body: some View {
            ServerForm(title: "Clone \(source.name)", submitLabel: "Clone", shownFields: ["target"], canSubmit: !name.isEmpty) {
                try await TrueNASNetworkManager.shared.send("boot.environment.clone", [["id": source.id, "target": name]])
                await done()
            } fields: { errors in
                Section { ValidatedField(key: "target", errors: errors) { TextField("Name", text: $name).autocorrectionDisabled().textInputAutocapitalization(.never) } }
            }
        }
    }
}

/// The disks the server starts from.
struct BootPoolView: View {
    @State private var pool: Draft?
    @State private var interval: Int64?
    @State private var failures = LoadFailures()
    @State private var pending: PendingAction?
    @State private var form: DiskForm.Purpose?
    @State private var problem: String?

    struct Disk: Identifiable {
        let id: String
        let name: String
        let status: String
    }
    private var disks: [Disk] {
        let data = pool?["topology"].object?["data"]?.array ?? []
        func leaves(_ node: JSONValue) -> [Disk] {
            guard let object = node.object else { return [] }
            let children = object["children"]?.array ?? []
            if !children.isEmpty { return children.flatMap(leaves) }
            let entry = Draft(object)
            return [Disk(id: entry.text("guid"), name: entry.text("disk").isEmpty ? entry.text("name") : entry.text("disk"), status: entry.text("status"))]
        }
        return data.flatMap(leaves)
    }

    var body: some View {
        ListState(isEmpty: pool == nil, failures: failures, sections: ["the boot disks"], empty: EmptyText("No Boot Pool", icon: "internaldrive", detail: ""), refresh: load) {
            List {
                if let pool {
                    Section {
                        LabeledContent("Status", value: pool.text("status").capitalized)
                        if let size = pool["size"].int, let used = pool["allocated"].int {
                            LabeledContent("Used", value: "\(used.formatted(.byteCount(style: .binary))) of \(size.formatted(.byteCount(style: .binary)))")
                        }
                        if let scan = pool["scan"].object.map({ Draft($0) }), !scan.text("function").isEmpty {
                            LabeledContent(scan.text("function") == "RESILVER" ? "Last resilver" : "Last scrub", value: scan.text("state").capitalized)
                        }
                    }
                    Section {
                        ForEach(disks) { disk in
                            HStack {
                                Label(disk.name, systemImage: "internaldrive")
                                Spacer()
                                Text(disk.status.capitalized).foregroundStyle(disk.status == "ONLINE" ? Color.secondary : Color.orange)
                                Menu("Actions for \(disk.name)", systemImage: "ellipsis.circle") {
                                    Button("Replace", systemImage: "arrow.triangle.swap") { form = .replace(disk) }
                                    if disks.count > 1 { Button("Detach", systemImage: "minus.circle", role: .destructive) { confirmDetaching(disk) } }
                                }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).requires("boot.replace")
                            }
                        }
                        if disks.count == 1 { Button("Add a Mirror Disk", systemImage: "plus") { form = .attach }.requires("boot.attach") }
                    } header: { Text("Disks") } footer: { if disks.count == 1 { Text("With a second disk, the server still starts when one fails.") } }
                    Section {
                        Button("Scrub Now", systemImage: "checkmark.shield") { scrub() }.requires("boot.scrub")
                        if let interval {
                            Stepper("Scrub every \(interval) days", value: Binding(get: { Int(interval) }, set: { set(interval: $0) }), in: 1...365).requires("boot.set_scrub_interval")
                        }
                    }
                }
            }
        }
        .tightTop()
        .navigationTitle("Boot Disks")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .confirmation($pending)
        .loadFailures(failures, shownInPlace: ["the boot disks"])
        .sheet(item: $form) { DiskForm(purpose: $0, done: load) }
        .errorAlert($problem)
        .task { await load() }
    }

    private func load() async {
        let network = TrueNASNetworkManager.shared
        if let value = failures.value("the boot disks", await attempt { try await network.fetchDraft("boot.get_state") }) { pool = value }
        interval = failures.extra("the scrub schedule", await attempt { try await network.fetchDraft("system.advanced.config") })?["boot_scrub"].int
    }

    private func scrub() {
        Task {
            do { try await JobCenter.shared.launch("boot.scrub", Data("[]".utf8), title: "Scrub boot disks", then: load) } catch { problem = error.localizedDescription }
        }
    }

    private func set(interval new: Int) {
        interval = Int64(new)
        Task {
            // Waits for the last of several taps.
            try? await Task.sleep(for: .milliseconds(700))
            guard interval == Int64(new) else { return }
            do { try await TrueNASNetworkManager.shared.send("boot.set_scrub_interval", [new]) } catch { problem = error.localizedDescription }
        }
    }

    private func confirmDetaching(_ disk: Disk) {
        pending = PendingAction(title: "Detach Boot Disk", target: disk.name, effects: ["The disk is erased.", "The server then depends on a single disk to start."], button: "Detach") {
            Task {
                do { try await TrueNASNetworkManager.shared.send("boot.detach", [disk.id]) } catch { problem = error.localizedDescription }
                await load()
            }
        }
    }

    struct DiskForm: View {
        enum Purpose: Identifiable {
            case attach, replace(Disk)
            var id: String { if case .replace(let disk) = self { disk.id } else { "attach" } }
        }
        let purpose: Purpose
        let done: () async -> Void
        @State private var disks: [UnusedDisk]?
        @State private var chosen = ""
        @State private var expands = false
        @State private var understands = false

        var body: some View {
            let isAttaching = if case .attach = purpose { true } else { false }
            ServerForm(title: isAttaching ? "Add Mirror Disk" : "Replace Boot Disk", submitLabel: isAttaching ? "Add" : "Replace", shownFields: [], canSubmit: !chosen.isEmpty && understands, isLong: true) {
                let params: [Any]
                switch purpose {
                case .attach: params = [chosen, ["expand": expands]]
                case .replace(let disk): params = [disk.id, chosen]
                }
                try await JobCenter.shared.launch(isAttaching ? "boot.attach" : "boot.replace", JSONSerialization.data(withJSONObject: params), title: isAttaching ? "Add boot disk" : "Replace boot disk", then: done)
            } fields: { _ in
                Section {
                    if let disks {
                        if disks.isEmpty { Text("No unused disks").foregroundStyle(.secondary) }
                        else { Picker("New disk", selection: $chosen) { if chosen.isEmpty { Text("Choose").tag("") }; ForEach(disks) { Text($0.title).tag($0.name) } } }
                    } else { ProgressView() }
                    if isAttaching { Toggle("Use the whole disk", isOn: $expands) }
                }
                Section { Toggle("Erase everything on \(chosen.isEmpty ? "the new disk" : chosen)", isOn: $understands) }
            }
            .task { disks = (await optional("the unused disks") { try await TrueNASNetworkManager.shared.fetchUnusedDisks() }) ?? [] }
        }
    }
}
