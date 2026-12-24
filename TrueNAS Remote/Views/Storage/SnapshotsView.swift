import SwiftUI

/// The snapshots of one dataset, with everything that can be done to them.
struct SnapshotsView: View {
    let dataset: String
    @Environment(StorageViewModel.self) private var vm
    @State private var query = ""
    @State private var selection: Set<String> = []
    @State private var isSelecting = false
    @State private var pending: PendingAction?
    @State private var form: NameForm?

    private struct NameForm: Identifiable {
        enum Kind { case clone, rename }
        let kind: Kind
        let snapshot: Snapshot
        var id: String { "\(kind)\(snapshot.id)" }
    }

    private var all: [Snapshot] { vm.snapshots.filter { $0.dataset == dataset } }

    var body: some View {
        let shown = query.isEmpty ? all : all.filter { $0.name.localizedStandardContains(query) }
        List(selection: $selection) {
            ForEach(shown) { snap in
                SnapshotRow(snapshot: snap) { actions(for: snap) }
                    .contextMenu { actions(for: snap) }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) { pending = deletion(of: [snap]) }
                            .requires("pool.snapshot.delete")
                            .disabled(snap.holdCount > 0)
                    }
            }
        }
        .tightTop()
        .environment(\.editMode, .constant(isSelecting ? .active : .inactive))
        .overlay {
            if vm.isLoadingSnapshots && all.isEmpty {
                ProgressView()
            } else if all.isEmpty {
                ContentUnavailableView("No Snapshots", systemImage: "camera", description: Text("This dataset has no snapshots."))
            } else if shown.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search snapshots")
        .navigationTitle("Snapshots")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(isSelecting ? "Done" : "Select") {
                    isSelecting.toggle()
                    selection = []
                }
                .disabled(all.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                let chosen = all.filter { selection.contains($0.id) }
                Button("Delete \(chosen.count) Snapshots", role: .destructive) { pending = deletion(of: chosen) }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(chosen.isEmpty || vm.isActing)
                    .requires("pool.snapshot.delete")
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("deleteSelected")
            }
        }
        .refreshable { await vm.refreshSnapshots(dataset: dataset) }
        .task { await vm.refreshSnapshots(dataset: dataset) }
        .accessNotice("pool.snapshot.create", "pool.snapshot.delete")
        .confirmation($pending)
        .errorAlert(Bindable(vm).errorMessage)
        .sheet(item: $form) { SnapshotNameForm(isClone: $0.kind == .clone, snapshot: $0.snapshot, vm: vm) }
    }

    @ViewBuilder private func actions(for snap: Snapshot) -> some View {
        Button("Clone to New Dataset", systemImage: "doc.on.doc") { form = NameForm(kind: .clone, snapshot: snap) }
            .requires("pool.snapshot.clone")
        Button("Rename", systemImage: "pencil") { form = NameForm(kind: .rename, snapshot: snap) }
            .requires("pool.snapshot.rename")
        if snap.holdCount > 0 {
            Button("Release Hold", systemImage: "lock.open") { Task { await vm.setHold(false, on: snap) } }
                .requires("pool.snapshot.hold")
        } else {
            Button("Hold", systemImage: "lock") { Task { await vm.setHold(true, on: snap) } }
                .requires("pool.snapshot.hold")
        }
        Button("Roll Back", systemImage: "arrow.uturn.backward.circle", role: .destructive) { pending = rollback(to: snap) }
            .requires("pool.snapshot.rollback")
        Button("Delete", systemImage: "trash", role: .destructive) { pending = deletion(of: [snap]) }
            .requires("pool.snapshot.delete")
            .disabled(snap.holdCount > 0)
    }

    private func deletion(of snaps: [Snapshot]) -> PendingAction {
        let held = snaps.filter { $0.holdCount > 0 }
        let doomed = snaps.filter { $0.holdCount == 0 }
        var effects = ["Files that only \(doomed.count == 1 ? "this snapshot still holds" : "these snapshots still hold") are lost."]
        if doomed.count > 1 { effects.insert(doomed.map(\.name).joined(separator: "\n"), at: 0) }
        if !held.isEmpty { effects.append("Kept, because they are on hold: " + held.map(\.name).joined(separator: ", ")) }
        return PendingAction(title: "Delete Snapshots",
                             target: doomed.count == 1 ? doomed[0].name : "\(dataset)", requiresName: true,
                             effects: effects,
                             button: doomed.count == 1 ? "Delete Snapshot" : "Delete \(doomed.count) Snapshots") {
            Task {
                await vm.deleteSnapshots(doomed)
                selection = []
                isSelecting = false
            }
        }
    }

    private func rollback(to snap: Snapshot) -> PendingAction {
        let newer = vm.snapshots(newerThan: snap)
        var effects = ["\(snap.dataset) returns to how it was \(snap.created.formatted()).",
                       "Everything written to it since then is lost."]
        if !newer.isEmpty {
            effects.append("\(newer.count) newer snapshot\(newer.count == 1 ? " is" : "s are") destroyed: "
                           + newer.map(\.name).joined(separator: ", "))
        }
        return PendingAction(title: "Roll Back", target: snap.name, requiresName: true, effects: effects,
                             button: "Roll Back") { Task { await vm.rollbackSnapshot(snap, destroyingNewer: !newer.isEmpty) } }
    }
}

private struct SnapshotNameForm: View {
    let isClone: Bool
    let snapshot: Snapshot
    let vm: StorageViewModel
    @State private var name: String

    init(isClone: Bool, snapshot: Snapshot, vm: StorageViewModel) {
        self.isClone = isClone
        self.snapshot = snapshot
        self.vm = vm
        _name = State(initialValue: isClone ? "\(snapshot.dataset)-\(snapshot.name)-clone" : snapshot.name)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        let key = isClone ? "dataset_dst" : "new_name"
        ServerForm(title: isClone ? "Clone Snapshot" : "Rename Snapshot", submitLabel: isClone ? "Clone" : "Rename",
                   shownFields: [key], canSubmit: !trimmed.isEmpty && trimmed != snapshot.name) {
            if isClone { try await vm.cloneSnapshot(snapshot, to: trimmed) }
            else { try await vm.renameSnapshot(snapshot, to: trimmed) }
        } fields: { errors in
            Section {
                LabeledContent("Snapshot", value: snapshot.name)
                ValidatedField(key: key, errors: errors) {
                    TextField(isClone ? "New dataset" : "New name", text: $name)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("newName")
                }
            } footer: {
                Text(isClone
                     ? "The new dataset must be in the same pool. While it exists, this snapshot cannot be deleted."
                     : "The server does not check whether the snapshot is in use. Renaming one that a replication task relies on can break that task.")
            }
        }
    }
}

private struct SnapshotRow<Actions: View>: View {
    let snapshot: Snapshot
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "camera.fill").foregroundStyle(.blue).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.name).font(.subheadline.weight(.medium))
                Text(snapshot.created, format: .dateTime.month().day().year().hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
                Text("\(snapshot.formattedReferenced) · \(snapshot.formattedUsed) only here")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if snapshot.holdCount > 0 {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.orange).accessibilityLabel("On hold")
            }
            Menu { actions } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Actions for \(snapshot.name)")
        }
        .padding(.vertical, 2)
    }
}
