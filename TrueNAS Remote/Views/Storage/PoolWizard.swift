import SwiftUI

/// Creates a pool, or adds disks to `pool`.
struct PoolWizard: View {
    let pool: StoragePool?
    let vm: StorageViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var layout = PoolLayout()
    @State private var name = ""
    @State private var nameProblem: String?
    @State private var encryption = Encryption.none
    @State private var passphrase = ""
    @State private var repeated = ""
    @State private var disks: [UnusedDisk]?
    @State private var problem: String?
    @State private var isReviewing = false
    @State private var isChecking = false
    @State private var isWorking = false

    private enum Encryption { case none, generated, passphrase }

    var body: some View {
        NavigationStack {
            Form {
                if pool == nil { basics }
                if let problem {
                    Section { Text(problem).foregroundStyle(.red) }
                } else if let disks {
                    ForEach(PoolLayout.Purpose.allCases) { GroupSection(purpose: $0, layout: $layout, disks: disks, isFixed: isFixed($0)) }
                } else {
                    Section { ProgressView() }
                }
            }
            .tightTop()
            .navigationTitle(pool.map { "Add to \($0.name)" } ?? "New Pool")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isChecking { ProgressView() } else { Button("Review") { Task { await review() } }.disabled(!canReview) }
                }
            }
            .navigationDestination(isPresented: $isReviewing) {
                PoolReview(pool: pool, name: name.trimmingCharacters(in: .whitespaces), layout: layout, secret: secret, vm: vm, isWorking: $isWorking) { dismiss() }
            }
        }
        .interactiveDismissDisabled(isWorking || !layout.used.isEmpty)
        .task { await load() }
    }

    private var basics: some View {
        Group {
            Section {
                TextField("Name", text: $name)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("poolName")
                if let nameProblem { Text(nameProblem).font(.caption).foregroundStyle(.red) }
            } footer: { Text("The name is part of every path, and cannot be changed here later.") }
            Section {
                Picker("Encryption", selection: $encryption) {
                    Text("None").tag(Encryption.none)
                    Text("Key kept by the server").tag(Encryption.generated)
                    Text("Passphrase").tag(Encryption.passphrase)
                }
                if encryption == .passphrase {
                    SecureField("Passphrase", text: $passphrase).textContentType(.newPassword)
                    SecureField("Repeat it", text: $repeated).textContentType(.newPassword)
                }
            } footer: {
                switch encryption {
                case .none:       Text("Datasets can still be encrypted one by one.")
                case .generated:  Text("Save a copy of the key afterwards, from the Encryption page of the pool\u{2019}s top dataset. Without it the data cannot be read on another system.")
                case .passphrase: Text("At least 8 characters. Nobody can recover a lost passphrase, and the pool stays locked after a restart until you enter it. Apps cannot run from such a pool.")
                }
            }
        }
    }

    private var secret: DatasetSecret? {
        switch encryption {
        case .none:       nil
        case .generated:  .generated
        case .passphrase: .passphrase(passphrase)
        }
    }

    private var canReview: Bool {
        guard layout.problems.isEmpty, !layout.used.isEmpty else { return false }
        if pool != nil { return true }
        return !name.trimmingCharacters(in: .whitespaces).isEmpty && !layout[.data].disks.isEmpty
            && (encryption != .passphrase || passphrase.count >= 8 && passphrase == repeated)
    }

    /// New data VDEVs must match those the pool has.
    private func isFixed(_ purpose: PoolLayout.Purpose) -> Bool { purpose == .data && existing != nil }
    private var existing: VDEV? { pool?.vdevs.first { $0.type == .data } }

    private func load() async {
        if let existing {
            let kind = existing.layout == "DISK" ? .stripe : PoolLayout.Layout(rawValue: existing.layout ?? "") ?? .mirror
            layout[.data] = PoolLayout.Group(layout: kind, width: max(existing.disks.count, kind.minimum))
        }
        do { disks = try await TrueNASNetworkManager.shared.fetchUnusedDisks() } catch { problem = error.localizedDescription }
    }

    private func review() async {
        nameProblem = nil
        guard pool == nil else { isReviewing = true; return }
        isChecking = true
        defer { isChecking = false }
        do {
            try await TrueNASNetworkManager.shared.validatePoolName(name.trimmingCharacters(in: .whitespaces))
            isReviewing = true
        } catch NetworkError.invalid(let errors) {
            nameProblem = errors.map(\.message).joined(separator: " ")
        } catch { nameProblem = error.localizedDescription }
    }
}

// MARK: - One purpose

private struct GroupSection: View {
    let purpose: PoolLayout.Purpose
    @Binding var layout: PoolLayout
    let disks: [UnusedDisk]
    let isFixed: Bool

    var body: some View {
        let group = layout[purpose]
        Section {
            NavigationLink {
                DiskChoice(purpose: purpose, disks: disks.filter { !layout.used.contains($0.name) || group.disks.contains($0) },
                           chosen: Binding(get: { layout[purpose].disks }, set: { choose($0) }))
            } label: {
                LabeledContent("Disks") {
                    Text(group.disks.isEmpty ? "None" : group.disks.count > 3 ? "\(group.disks.count)" : group.disks.map(\.name).joined(separator: ", "))
                }
            }
            .accessibilityIdentifier("disks.\(purpose.rawValue)")
            if isFixed {
                LabeledContent("Layout", value: group.layout.title)
            } else if !group.disks.isEmpty || purpose == .data, purpose.layouts.count > 1 {
                Picker("Layout", selection: Binding(get: { group.layout }, set: { change(to: $0) })) {
                    ForEach(purpose.layouts) { Text($0.title).tag($0) }
                }
            }
            if !group.disks.isEmpty {
                if group.layout.isDraid {
                    Stepper("Data disks per group: \(group.draidData)", value: $layout[purpose].draidData, in: 1...32)
                    Stepper("Distributed spares: \(group.draidSpares)", value: $layout[purpose].draidSpares, in: 0...4)
                } else if group.layout != .stripe, group.disks.count > group.layout.minimum || group.width != group.disks.count {
                    if isFixed {
                        LabeledContent("Disks per VDEV", value: "\(group.width)")
                    } else {
                        Picker("Disks per VDEV", selection: $layout[purpose].width) { ForEach(widths(group), id: \.self) { Text("\($0)").tag($0) } }
                    }
                }
                if let problem = group.problem { Text(problem).font(.callout).foregroundStyle(.red) }
                if group.hasMixedSizes, group.layout != .stripe {
                    Text("The disks differ in size. Only as much of each is used as the smallest has.").font(.callout).foregroundStyle(.orange)
                }
            }
        } header: { Text(purpose == .data ? purpose.title : "\(purpose.title) (optional)") } footer: { Text(purpose.explanation) }
    }

    private func widths(_ group: PoolLayout.Group) -> [Int] {
        let count = group.disks.count
        let fitting = (group.layout.minimum...max(count, group.layout.minimum)).filter { count % $0 == 0 }
        return fitting.contains(group.width) ? fitting : (fitting + [group.width]).sorted()
    }

    /// One VDEV of all disks unless the user splits them, as long as that still works out.
    private func choose(_ new: [UnusedDisk]) {
        let old = layout[purpose]
        layout[purpose].disks = new
        if !isFixed, old.width == max(old.disks.count, old.layout.minimum) || new.count % old.width != 0 {
            layout[purpose].width = max(new.count, old.layout.minimum)
        }
    }

    private func change(to new: PoolLayout.Layout) {
        layout[purpose].layout = new
        layout[purpose].width = max(layout[purpose].disks.count, new.minimum)
        if new.isDraid { layout[purpose].draidData = max(1, layout[purpose].disks.count - new.parity - layout[purpose].draidSpares) }
    }
}

private struct DiskChoice: View {
    let purpose: PoolLayout.Purpose
    let disks: [UnusedDisk]
    @Binding var chosen: [UnusedDisk]

    var body: some View {
        List {
            Section {
                ForEach(disks) { disk in
                    let isChosen = chosen.contains(disk)
                    Button { if isChosen { chosen.removeAll { $0 == disk } } else { chosen.append(disk) } } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(disk.title).foregroundStyle(Color.primary)
                                Text([disk.model, disk.serial].compactMap { $0 }.joined(separator: ", ")).font(.caption).foregroundStyle(Color.secondary)
                                if let old = disk.exportedZpool { Text("Has data of exported pool \(old)").font(.caption).foregroundStyle(.orange) }
                            }
                        }
                    }
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            } footer: { if !disks.isEmpty { Text("Everything on the chosen disks is lost.") } }
        }
        .overlay {
            if disks.isEmpty { ContentUnavailableView("No Unused Disks", systemImage: "internaldrive", description: Text("Every disk already belongs to a pool or is chosen for something else.")) }
        }
        .tightTop()
        .navigationTitle("\(purpose.title) Disks")
        .toolbarTitleDisplayMode(.inline)
    }
}

// MARK: - Review

private struct PoolReview: View {
    let pool: StoragePool?
    let name: String
    let layout: PoolLayout
    let secret: DatasetSecret?
    let vm: StorageViewModel
    @Binding var isWorking: Bool
    let finished: () -> Void
    @State private var problems: [String] = []
    @State private var accepted = false

    private var target: String { pool?.name ?? name }
    private var erased: [UnusedDisk] { PoolLayout.Purpose.allCases.flatMap { layout[$0].disks } }

    var body: some View {
        List {
            Section {
                LabeledContent("Pool", value: target)
                if pool == nil {
                    LabeledContent("Encryption", value: secret == nil ? "None" : secret == .generated ? "Key kept by the server" : "Passphrase")
                }
                if !layout[.data].disks.isEmpty {
                    LabeledContent(pool == nil ? "Usable space" : "Added space",
                                   value: "about " + ByteCountFormatter.string(fromByteCount: layout[.data].usableBytes, countStyle: .decimal))
                }
            }
            ForEach(PoolLayout.Purpose.allCases.filter { !layout[$0].disks.isEmpty }) { purpose in
                Section(purpose.title) {
                    ForEach(Array(layout[purpose].vdevs.enumerated()), id: \.offset) { _, disks in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(purpose == .spare ? "Hot spares" : purpose == .cache ? "Cache" : layout[purpose].layout.title).font(.body.weight(.medium))
                            Text(disks.map(\.name).joined(separator: ", ")).font(.callout.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if layout[.data].layout == .stripe, !layout[.data].disks.isEmpty {
                Section { Label("There is no protection. If any one of these disks fails, the whole pool is lost.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            if !problems.isEmpty { Section { ForEach(problems, id: \.self) { Text($0).foregroundStyle(.red) } } }
            Section {
                Toggle("Erase \(erased.count) disk\(erased.count == 1 ? "" : "s")", isOn: $accepted).tint(.red).disabled(isWorking)
                Button { Task { await create() } } label: {
                    HStack {
                        Text(pool == nil ? "Create Pool" : "Add to Pool")
                        if isWorking { ProgressView() }
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(!accepted || isWorking)
                .requires(pool == nil ? "pool.create" : "pool.update")
            } footer: { Text("Everything on \(erased.map(\.name).joined(separator: ", ")) is lost. This cannot be undone.") }
        }
        .listStyle(.insetGrouped)
        .tightTop()
        .navigationTitle("Review")
        .toolbarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isWorking)
    }

    private func create() async {
        isWorking = true
        problems = []
        defer { isWorking = false }
        let network = TrueNASNetworkManager.shared
        do {
            let topology = try JSONSerialization.data(withJSONObject: layout.parameters)
            let job = if let pool { try await network.addToPool(id: pool.id, topology: topology) }
                      else { try await network.createPool(name: name, topology: topology, secret: secret) }
            try await JobCenter.shared.follow(job, title: pool == nil ? "Create \(target)" : "Add disks to \(target)")
            Notices.shared.show(pool == nil ? "\(target) created" : "Disks added to \(target)")
            await vm.refresh(force: true)
            await vm.refreshDatasets(force: true)
            finished()
        } catch NetworkError.invalid(let errors) {
            problems = errors.map(\.message)
        } catch { problems = [error.localizedDescription] }
    }
}
