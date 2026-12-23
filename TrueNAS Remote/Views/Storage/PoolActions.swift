import SwiftUI

// MARK: - VDEV

/// A group of disks in a pool, and what can be done with it.
struct VDEVDetailView: View {
    let poolID: Int
    let vdevID: String
    @Environment(StorageViewModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    @State private var pending: PendingAction?
    @State private var isExtending = false

    private var pool: StoragePool? { vm.pools.first { $0.id == poolID } }
    private var vdev: VDEV? { pool?.vdevs.first { $0.id == vdevID } }

    var body: some View {
        List {
            if let pool, let vdev {
                Section {
                    LabeledContent("Purpose", value: vdev.type.label)
                    LabeledContent("Layout", value: vdev.layoutTitle)
                    LabeledContent("Status") { Text(vdev.status.label).foregroundStyle(vdev.status.color) }
                }
                Section("Disks") {
                    ForEach(vdev.disks) { disk in
                        NavigationLink { PoolMemberView(poolID: poolID, vdevID: vdevID, diskID: disk.id) } label: {
                            LabeledContent {
                                Text((disk.member?.status ?? .unknown).label).foregroundStyle((disk.member?.status ?? .unknown).color)
                            } label: { Label(disk.id, systemImage: "internaldrive") }
                        }
                    }
                }
                if let guid = vdev.guid {
                    Section {
                        if let title = vdev.extendTitle {
                            Button(title, systemImage: "plus.rectangle.on.rectangle") { isExtending = true }.requires("pool.attach")
                        }
                        if pool.canRemove(vdev) {
                            Button("Remove", systemImage: "minus.circle", role: .destructive) { confirmRemoval(of: vdev, guid: guid, from: pool) }
                                .requires("pool.remove")
                        }
                    }
                    .disabled(vm.isActing)
                }
            }
        }
        .listStyle(.insetGrouped)
        .tightTop()
        .navigationTitle(vdev?.type.label ?? "VDEV")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .confirmation($pending)
        .sheet(isPresented: $isExtending) {
            if let pool, let vdev, let guid = vdev.guid { ExtendForm(pool: pool, vdev: vdev, guid: guid, vm: vm) }
        }
        .errorAlert(Bindable(vm).errorMessage)
        .onChange(of: vdev == nil) { _, isGone in if isGone { dismiss() } }
    }

    private func confirmRemoval(of vdev: VDEV, guid: String, from pool: StoragePool) {
        let names = vdev.disks.map(\.id).joined(separator: ", ")
        let holdsData = ![.cache, .log, .spare].contains(vdev.type)
        pending = PendingAction(title: "Remove \(vdev.type.label)", target: pool.name, requiresName: holdsData,
                                effects: [holdsData ? "Its data is first moved to the rest of the pool, which needs enough free space and can take hours."
                                                    : "The pool keeps its data and goes on working without it.",
                                          "These disks are then wiped: \(names)."],
                                button: "Remove") {
            vm.runInBackground("Remove from \(pool.name)", done: "\(names) removed") { try await $0.removeVDEV(pool: pool.id, guid: guid) }
        }
    }
}

extension VDEV {
    var layoutTitle: String {
        switch layout {
        case "DISK", "STRIPE", nil: disks.count > 1 ? "Stripe" : "Single disk"
        case "MIRROR": "\(disks.count)-way mirror"
        case let name?: name.capitalized.replacingOccurrences(of: "Raidz", with: "RAIDZ").replacingOccurrences(of: "Draid", with: "dRAID")
        }
    }

    /// `nil` when the server cannot add a disk to it.
    var extendTitle: String? {
        guard type != .cache, type != .spare else { return nil }
        switch layout {
        case "DISK": return "Turn into a Mirror"
        case "MIRROR": return "Add a Disk to the Mirror"
        case "RAIDZ1", "RAIDZ2", "RAIDZ3": return "Expand with a Disk"
        default: return nil
        }
    }
}

extension StoragePool {
    /// ZFS cannot remove a VDEV that holds data from a pool with RAIDZ, nor the last one.
    func canRemove(_ vdev: VDEV) -> Bool {
        if [.cache, .log, .spare].contains(vdev.type) { return true }
        if vdevs.contains(where: { $0.layout?.hasPrefix("RAIDZ") == true || $0.layout?.hasPrefix("DRAID") == true }) { return false }
        return vdev.type != .data || vdevs.filter { $0.type == .data }.count > 1
    }
}

// MARK: - Disk in a pool

struct PoolMemberView: View {
    let poolID: Int
    let vdevID: String
    let diskID: String
    @Environment(StorageViewModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    @State private var pending: PendingAction?
    @State private var isReplacing = false

    private var pool: StoragePool? { vm.pools.first { $0.id == poolID } }
    private var vdev: VDEV? { pool?.vdevs.first { $0.id == vdevID } }
    private var disk: Disk? { vdev?.disks.first { $0.id == diskID } }

    var body: some View {
        List {
            if let pool, let vdev, let disk {
                let status = disk.member?.status ?? .unknown
                Section {
                    LabeledContent("Status") { Text(status.label).foregroundStyle(status.color) }
                    LabeledContent("Pool", value: pool.name)
                    LabeledContent("Part of", value: "\(vdev.type.label), \(vdev.layoutTitle)")
                }
                Section("Errors") {
                    LabeledContent("Read", value: "\(disk.readErrors)")
                    LabeledContent("Write", value: "\(disk.writeErrors)")
                    LabeledContent("Checksum", value: "\(disk.checksumErrors)")
                }
                if vm.disks.contains(where: { $0.id == disk.id }) {
                    Section { NavigationLink { DiskDetailView(disk: disk) } label: { Label("Disk Details", systemImage: "internaldrive") } }
                }
                if let guid = disk.member?.guid {
                    Section { actions(pool, vdev, disk, status, guid) }
                        .disabled(vm.isActing)
                }
            }
        }
        .listStyle(.insetGrouped)
        .tightTop()
        .navigationTitle(diskID)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .confirmation($pending)
        .sheet(isPresented: $isReplacing) {
            if let pool, let disk, let guid = disk.member?.guid { ReplaceForm(pool: pool, disk: disk, guid: guid, vm: vm) }
        }
        .errorAlert(Bindable(vm).errorMessage)
        .onChange(of: disk == nil) { _, isGone in if isGone { dismiss() } }
    }

    @ViewBuilder
    private func actions(_ pool: StoragePool, _ vdev: VDEV, _ disk: Disk, _ status: PoolStatus, _ guid: String) -> some View {
        Button("Replace", systemImage: "arrow.left.arrow.right") { isReplacing = true }.requires("pool.replace")
        if status == .offline {
            Button("Bring Online", systemImage: "power") {
                Task { await vm.changeDisk("\(disk.id) is online") { try await $0.onlineDisk(pool: pool.id, guid: guid) } }
            }
            .requires("pool.online")
        } else if status == .online, vdev.disks.count > 1 {
            Button("Take Offline", systemImage: "poweroff", role: .destructive) {
                pending = PendingAction(title: "Take Disk Offline", target: disk.id,
                                        effects: ["\(pool.name) stops using this disk and becomes degraded.",
                                                  "Until it is back, the pool survives fewer disk failures, or none."],
                                        button: "Take Offline") {
                    Task { await vm.changeDisk("\(disk.id) is offline") { try await $0.offlineDisk(pool: pool.id, guid: guid) } }
                }
            }
            .requires("pool.offline")
        }
        if vdev.layout == "MIRROR", vdev.disks.count > 1 {
            Button("Detach from Mirror", systemImage: "minus.circle", role: .destructive) {
                pending = PendingAction(title: "Detach Disk", target: disk.id,
                                        effects: ["The disk permanently leaves \(pool.name).",
                                                  vdev.disks.count == 2 ? "The other disk is then the only copy. If it fails, the pool is lost."
                                                                        : "The mirror keeps \(vdev.disks.count - 1) copies."],
                                        button: "Detach") {
                    Task { await vm.changeDisk("\(disk.id) detached") { try await $0.detachDisk(pool: pool.id, guid: guid) } }
                }
            }
            .requires("pool.detach")
        }
    }
}

// MARK: - Choosing a disk

private struct UnusedDiskPicker: View {
    @Binding var choice: UnusedDisk?
    @State private var disks: [UnusedDisk]?
    @State private var problem: String?

    var body: some View {
        Section {
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else if let disks, disks.isEmpty {
                Text("There is no unused disk in this server.").foregroundStyle(.secondary)
            } else if let disks {
                ForEach(disks) { disk in
                    Button { choice = disk } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(disk.title).foregroundStyle(Color.primary)
                                Text([disk.model, disk.serial].compactMap { $0 }.joined(separator: ", ")).font(.caption).foregroundStyle(Color.secondary)
                                if let old = disk.exportedZpool {
                                    Text("Has data of exported pool \(old)").font(.caption).foregroundStyle(.orange)
                                }
                            }
                            Spacer()
                            if choice == disk { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                    .accessibilityAddTraits(choice == disk ? .isSelected : [])
                }
            } else {
                ProgressView()
            }
        } header: { Text("New disk") } footer: { Text("Everything on the new disk is lost.") }
        .task {
            do { disks = try await TrueNASNetworkManager.shared.fetchUnusedDisks() } catch { problem = error.localizedDescription }
        }
    }
}

private struct ReplaceForm: View {
    let pool: StoragePool
    let disk: Disk
    let guid: String
    let vm: StorageViewModel
    @State private var choice: UnusedDisk?
    @State private var force = false

    var body: some View {
        ServerForm(title: "Replace \(disk.id)", submitLabel: "Replace", shownFields: ["force"], canSubmit: choice != nil, isLong: true) {
            guard let choice else { return }
            let job = try await TrueNASNetworkManager.shared.replaceDisk(pool: pool.id, guid: guid, with: choice, force: force)
            vm.runInBackground("Replace \(disk.id)", done: "\(choice.name) added. \(pool.name) is being rebuilt.") { _ in job }
        } fields: { errors in
            UnusedDiskPicker(choice: $choice)
            Section {
                ValidatedField(key: "force", errors: errors) { Toggle("Erase existing data", isOn: $force) }
            } footer: { Text("Needed when the new disk was used before. Without it the server refuses such a disk.") }
        }
    }
}

private struct ExtendForm: View {
    let pool: StoragePool
    let vdev: VDEV
    let guid: String
    let vm: StorageViewModel
    @State private var choice: UnusedDisk?

    var body: some View {
        ServerForm(title: vdev.extendTitle ?? "Add Disk", submitLabel: "Add", shownFields: [], canSubmit: choice != nil, isLong: true) {
            guard let choice else { return }
            let job = try await TrueNASNetworkManager.shared.attachDisk(pool: pool.id, vdev: guid, disk: choice)
            vm.runInBackground("Add \(choice.name) to \(pool.name)", done: "\(choice.name) added to \(pool.name)") { _ in job }
        } fields: { _ in
            UnusedDiskPicker(choice: $choice)
            if vdev.layout?.hasPrefix("RAIDZ") == true {
                Section { Text("Expanding can take many hours. The pool stays usable, and the disk cannot be removed again.").foregroundStyle(.secondary) }
            }
        }
    }
}

// MARK: - Export

struct ExportPoolForm: View {
    let pool: StoragePool
    let vm: StorageViewModel
    @State private var attachments: [String]?
    @State private var processes: [String] = []
    @State private var problem: String?
    @State private var destroy = false
    @State private var deleteConfiguration = false
    @State private var restartServices = false
    @State private var typed = ""

    var body: some View {
        ServerForm(title: "Export \(pool.name)", submitLabel: destroy ? "Destroy" : "Export", shownFields: [],
                   // Not before the user could see what is affected.
                   canSubmit: attachments != nil && typed.trimmingCharacters(in: .whitespaces) == pool.name, isLong: true) {
            let job = try await TrueNASNetworkManager.shared.exportPool(id: pool.id, destroy: destroy, deleteConfiguration: deleteConfiguration,
                                                                        restartServices: restartServices)
            try await JobCenter.shared.follow(job, title: "\(destroy ? "Destroy" : "Export") \(pool.name)")
            Notices.shared.show("\(pool.name) \(destroy ? "destroyed" : "exported")")
            await vm.refresh(force: true)
        } fields: { _ in
            Section {
                if let problem {
                    Text("Could not check what uses this pool. \(problem)").foregroundStyle(.red)
                } else if let attachments {
                    if attachments.isEmpty && processes.isEmpty { Text("Nothing else uses this pool.").foregroundStyle(.secondary) }
                    ForEach(attachments, id: \.self) { Text($0) }
                    if !processes.isEmpty { Text("Open files: \(processes.joined(separator: ", "))") }
                } else {
                    ProgressView()
                }
            } header: { Text("Stops working") }
            Section {
                Toggle("Delete their settings too", isOn: $deleteConfiguration)
                Toggle("Restart services with open files", isOn: $restartServices)
            } footer: {
                Text(deleteConfiguration ? "The shares and tasks above are deleted for good."
                                         : "The shares and tasks above are switched off, and on again when the pool is imported.")
            }
            Section {
                Toggle("Destroy all data", isOn: $destroy).tint(.red)
            } footer: {
                Text(destroy ? "Every file, dataset and snapshot in \(pool.name) is lost. This cannot be undone."
                             : "The data stays on the disks, and the pool can be imported again, here or on another system. Save the keys of encrypted datasets first.")
                    .foregroundStyle(destroy ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
            Section("Type \(pool.name) to continue") {
                TextField(pool.name, text: $typed)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("confirmName")
            }
        }
        .task {
            let network = TrueNASNetworkManager.shared
            do {
                processes = try await network.poolProcesses(id: pool.id)
                attachments = try await network.poolAttachments(id: pool.id)
            } catch { problem = error.localizedDescription }
        }
    }
}

// MARK: - Import

struct ImportPoolView: View {
    let vm: StorageViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var found: [ImportablePool]?
    @State private var problem: String?
    @State private var importing: String?

    var body: some View {
        NavigationStack {
            List {
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
                if let found, !found.isEmpty {
                    Section {
                        ForEach(found) { pool in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(pool.name).font(.body.weight(.medium))
                                    Text([pool.status.capitalized, pool.hostname.map { "last used by \($0)" }].compactMap { $0 }.joined(separator: ", "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if importing == pool.guid {
                                    ProgressView()
                                } else {
                                    Button("Import") { Task { await add(pool) } }.buttonStyle(.bordered).disabled(importing != nil)
                                }
                            }
                        }
                    } footer: { Text("Make sure no other system is using the pool. Encrypted datasets stay locked until you unlock them.") }
                }
            }
            .overlay {
                if found == nil, problem == nil {
                    ProgressView("Looking for pools…")
                } else if found?.isEmpty == true {
                    ContentUnavailableView("No Pools Found", systemImage: "externaldrive.badge.questionmark",
                                           description: Text("No disk in this server has a pool that could be imported."))
                }
            }
            .navigationTitle("Import Pool")
            .toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .interactiveDismissDisabled(importing != nil)
        .task { await search() }
    }

    private func search() async {
        let network = TrueNASNetworkManager.shared
        do {
            let job = try await network.findImportablePools()
            try await JobCenter.shared.follow(job, title: "Look for pools")
            found = try await network.jobResult(job, as: [ImportablePool].self)
        } catch { problem = error.localizedDescription }
    }

    private func add(_ pool: ImportablePool) async {
        importing = pool.guid
        problem = nil
        defer { importing = nil }
        do {
            let job = try await TrueNASNetworkManager.shared.importPool(guid: pool.guid)
            try await JobCenter.shared.follow(job, title: "Import \(pool.name)")
            Notices.shared.show("\(pool.name) imported")
            await vm.refresh(force: true)
            await vm.refreshDatasets(force: true)
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}
