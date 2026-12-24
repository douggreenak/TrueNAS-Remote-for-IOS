import SwiftUI

struct DataProtectionView: View {
    let title: String
    /// Which of `tabs` to offer.
    let shown: [Int]
    @Environment(DataProtectionViewModel.self) private var vm
    @Environment(SettingsViewModel.self)       private var settings
    @Environment(\.isCompactMode)              private var isCompactMode
    @State private var segment       = 0  // 0=Snapshots 1=Replication 2=Cloud 3=Rsync 4=Scrub 5=VMware
    @State private var builtSegments : Set<Int> = [0]
    @Environment(StorageViewModel.self)        private var storage
    @State private var scrubForm     : ScrubSheet?
    @State private var pending       : PendingAction?

    @State private var taskSheet     : TaskSheet?
    @State private var isAddingVMware = false

    private enum TaskSheet: Identifiable {
        case snapshot(Draft?), deleteSnapshot(SnapshotTask), rsync(Draft?)
        var id: String {
            switch self {
            case .snapshot(let task): "snapshot\(task?["id"].int ?? 0)"
            case .deleteSnapshot(let task): "delete\(task.id)"
            case .rsync(let task): "rsync\(task?["id"].int ?? 0)"
            }
        }
    }

    private enum ScrubSheet: Identifiable {
        case new, edit(ScrubTask), resilver(ResilverSettings)
        var id: String {
            switch self {
            case .new: "new"
            case .edit(let task): "edit\(task.id)"
            case .resilver: "resilver"
            }
        }
    }

    private let tabs: [(label: String, icon: String)] = [
        ("Snapshots",   "camera.badge.clock"),
        ("Replication", "arrow.triangle.2.circlepath"),
        ("Cloud Sync",  "cloud.fill"),
        ("Rsync",       "arrow.left.arrow.right"),
        ("Scrub",       "sparkles"),
        ("VMware",      "square.stack.3d.up"),
    ]

    init(title: String = "Data Protection", shown: [Int] = Array(0..<6)) {
        self.title = title
        self.shown = shown
        _segment = State(initialValue: shown[0])
        _builtSegments = State(initialValue: [shown[0]])
    }

    var body: some View {
        tabContent
            .animation(.none, value: segment)   // instant switch, no flicker
            .onKeyPress(.leftArrow) {
                guard let next = shown.neighbour(of: segment, -1) else { return .ignored }
                segment = next; return .handled
            }
            .onKeyPress(.rightArrow) {
                guard let next = shown.neighbour(of: segment, 1) else { return .ignored }
                segment = next; return .handled
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if shown.count > 1 {
                        SegmentBar(tabs: tabs, shown: shown, selection: $segment)
                    }
                    Divider()
                }
            }
            .navigationTitle(title)
            .onChange(of: segment) { _, new in builtSegments.insert(new) }
            .opensRequestedTab(title: title, shown: shown, segment: $segment)
            .loadFailures(vm.failures, shownInPlace: ["snapshot tasks", "replication", "cloud sync",
                                                      "rsync tasks", "scrub schedules"])
            .accessNotice("pool.snapshottask.run", "replication.run", "cloudsync.sync", "rsynctask.run")
            .toolbarTitleDisplayMode(.inline)
            .activityButton()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if vm.isLoading { ProgressView().controlSize(.small) }
                }
                if [0, 3, 5].contains(segment) {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Add Task", systemImage: "plus") {
                            switch segment {
                            case 0:  taskSheet = .snapshot(nil)
                            case 3:  taskSheet = .rsync(nil)
                            default: isAddingVMware = true
                            }
                        }
                        .requires(segment == 0 ? "pool.snapshottask.create" : segment == 3 ? "rsynctask.create" : "vmware.create")
                    }
                }
                if segment == 4 {
                    ToolbarItem(placement: .primaryAction) {
                        Menu("Scrub Options", systemImage: "ellipsis") {
                            Button("Add Schedule", systemImage: "plus") { scrubForm = .new }.requires("pool.scrub.create")
                            Button("Resilver Priority", systemImage: "gauge.with.dots.needle.67percent") { Task { await openResilver() } }
                                .requires("pool.resilver.update")
                        }
                    }
                }
            }
            .task { await vm.refresh() }
            .task(id: segment) { if segment == 4 { await storage.refresh() } }
            .confirmation($pending)
            .sheet(item: $scrubForm) { sheet in
                switch sheet {
                case .new:
                    ScrubForm(task: nil, pools: storage.pools.filter { pool in !vm.scrubTasks.contains { $0.poolID == pool.id } }, vm: vm)
                case .edit(let task):         ScrubForm(task: task, pools: [], vm: vm)
                case .resilver(let settings): ResilverForm(settings: settings)
                }
            }
            .background {
                Color.clear.sheet(item: $taskSheet) { sheet in
                    let saved: () async -> Void = { await vm.refresh(force: true) }
                    switch sheet {
                    case .snapshot(let task):       SnapshotTaskForm(task: task, saved: saved)
                    case .deleteSnapshot(let task): SnapshotTaskDeletion(task: task, saved: saved)
                    case .rsync(let task):          ObjectForm(type: .rsync, object: task, saved: saved) { RsyncFields(draft: $0, errors: $1) }
                    }
                }
            }
            .errorAlert(Bindable(vm).errorMessage)
    }

    /// Reads all settings of a task before editing it.
    private func edit(_ service: String, id: Int) {
        Task {
            do {
                let task = try await TrueNASNetworkManager.shared.fetchDraft(service, id: id)
                taskSheet = service == "rsynctask" ? .rsync(ObjectType.rsync.normalize(task)) : .snapshot(task)
            } catch { vm.errorMessage = error.localizedDescription }
        }
    }

    // MARK: - Content switcher
    @ViewBuilder
    private var tabContent: some View {
        ZStack {
            if builtSegments.contains(0) {
                snapshotsList.opacity(segment == 0 ? 1 : 0).allowsHitTesting(segment == 0)
            }
            if builtSegments.contains(1) {
                replicationList.opacity(segment == 1 ? 1 : 0).allowsHitTesting(segment == 1)
            }
            if builtSegments.contains(2) {
                cloudSyncList.opacity(segment == 2 ? 1 : 0).allowsHitTesting(segment == 2)
            }
            if builtSegments.contains(3) {
                rsyncList.opacity(segment == 3 ? 1 : 0).allowsHitTesting(segment == 3)
            }
            if builtSegments.contains(4) {
                scrubList.opacity(segment == 4 ? 1 : 0).allowsHitTesting(segment == 4)
            }
            if builtSegments.contains(5) {
                ObjectPage(type: .vmware, isAdding: $isAddingVMware) { VMwareFields(draft: $0, errors: $1) }
                    .opacity(segment == 5 ? 1 : 0).allowsHitTesting(segment == 5)
            }
        }
    }

    // MARK: - Snapshot Tasks
    private var snapshotsList: some View {
        ItemList(items: vm.snapshotTasks, failures: vm.failures, section: "snapshot tasks",
                 empty: EmptyText("No Snapshot Tasks", icon: "camera.badge.clock", detail: "No periodic snapshot tasks configured."),
                 searchText: { [$0.dataset, $0.schedule] },
                 sorts: [.text("Dataset") { $0.dataset },
                         .newest("Last Run") { $0.lastRun }],
                 refresh: { await vm.refresh(force: true) }) { task in
            SnapshotTaskRow(task: task,
                           isRunning: vm.runningIDs.contains(task.id),
                           onEdit: { edit("pool.snapshottask", id: task.id) }) {
                Haptics.impact()
                Task { await vm.runSnapshotTask(task) }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Delete", systemImage: "trash", role: .destructive) { taskSheet = .deleteSnapshot(task) }.requires("pool.snapshottask.delete")
            }
        }
    }

    // MARK: - Replication (tappable for detail)
    private var replicationList: some View {
        ItemList(items: vm.replication, failures: vm.failures, section: "replication",
                 empty: EmptyText("No Replication Tasks", icon: "arrow.triangle.2.circlepath", detail: "No replication tasks configured."),
                 searchText: { [$0.name, $0.sourcePath, $0.targetPath] },
                 sorts: [.text("Name") { $0.name },
                         .newest("Last Run") { $0.lastRun }],
                 refresh: { await vm.refresh(force: true) }) { task in
            NavigationLink(destination: ReplicationDetailView(task: task) {
                Haptics.impact()
                Task { await vm.runReplication(task) }
            }.errorAlert(Bindable(vm).errorMessage)) {
                ReplicationRow(task: task,
                               isRunning: vm.runningIDs.contains(task.id)) {
                    Haptics.impact()
                    Task { await vm.runReplication(task) }
                }
            }
        }
    }

    // MARK: - Cloud Sync (tappable for detail)
    private var cloudSyncList: some View {
        ItemList(items: vm.cloudSync, failures: vm.failures, section: "cloud sync",
                 empty: EmptyText("No Cloud Sync Tasks", icon: "cloud.fill", detail: "No cloud sync tasks configured."),
                 searchText: { [$0.description, $0.path, $0.provider] },
                 sorts: [.text("Name") { $0.description },
                         .newest("Last Run") { $0.lastRun }],
                 refresh: { await vm.refresh(force: true) }) { task in
            NavigationLink(destination: CloudSyncDetailView(task: task) {
                Haptics.impact()
                Task { await vm.runCloudSync(task) }
            }.errorAlert(Bindable(vm).errorMessage)) {
                CloudSyncRow(task: task,
                             isRunning: vm.runningIDs.contains(task.id),
                             onRun: {
                                 Haptics.impact()
                                 Task { await vm.runCloudSync(task) }
                             },
                             onAbort: { Task { await vm.abortCloudSync(task) } })
            }
        }
    }

    // MARK: - Rsync
    private var rsyncList: some View {
        ItemList(items: vm.rsyncTasks, failures: vm.failures, section: "rsync tasks",
                 empty: EmptyText("No Rsync Tasks", icon: "arrow.left.arrow.right", detail: "No rsync tasks configured."),
                 searchText: { [$0.path, $0.remoteHost, $0.remotePath] },
                 sorts: [.text("Path") { $0.path },
                         .newest("Last Run") { $0.lastRun }],
                 refresh: { await vm.refresh(force: true) }) { task in
            RsyncRow(task: task,
                     isRunning: vm.runningIDs.contains(task.id),
                     onEdit: { edit("rsynctask", id: task.id) }) {
                Haptics.impact()
                Task { await vm.runRsync(task) }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    pending = PendingAction(title: "Delete Rsync Task", target: task.path, effects: ObjectType.rsync.deletionEffects(Draft()), button: "Delete") {
                        Task {
                            do { try await TrueNASNetworkManager.shared.remove("rsynctask.delete", id: task.id); Notices.shared.show("Rsync task deleted") }
                            catch { vm.errorMessage = error.localizedDescription }
                            await vm.refresh(force: true)
                        }
                    }
                }
                .requires("rsynctask.delete")
            }
        }
    }

    // MARK: - Scrub
    private var scrubList: some View {
        ItemList(items: vm.scrubTasks, failures: vm.failures, section: "scrub schedules",
                 empty: EmptyText("No Scrub Tasks", icon: "sparkles", detail: "No scrub tasks configured."),
                 searchText: { [$0.poolName, $0.schedule] },
                 sorts: [.text("Pool") { $0.poolName },
                         .newest("Last Run") { $0.lastRun }],
                 refresh: { await vm.refresh(force: true) }) { task in
            Button { scrubForm = .edit(task) } label: { ScrubRow(task: task).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .requires("pool.scrub.update")
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        pending = PendingAction(title: "Delete Schedule", target: "Scrub of \(task.poolName)",
                                                effects: ["\(task.poolName) is no longer checked for damaged data unless you start a scrub yourself."],
                                                button: "Delete Schedule") { Task { await vm.deleteScrub(task) } }
                    }
                    .requires("pool.scrub.delete")
                }
        }
    }

    private func openResilver() async {
        do { scrubForm = .resilver(try await TrueNASNetworkManager.shared.fetchResilver()) }
        catch { vm.errorMessage = error.localizedDescription }
    }
}

// MARK: - Replication Detail View
struct ReplicationDetailView: View {
    let task: ReplicationTask
    let onRun: () -> Void

    var body: some View {
        List {
            Section("Task") {
                LabeledContent("Name", value: task.name)
                LabeledContent("Direction", value: task.direction)
                LabeledContent("Transport", value: task.transport)
                LabeledContent("Enabled", value: task.enabled ? "Yes" : "No")
            }

            Section("Paths") {
                VStack(alignment: .leading, spacing: 4) {
                    InlineLabel("Source", systemImage: task.direction == "PUSH"
                          ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(task.sourcePath)
                        .font(.subheadline.monospaced())
                        .textSelection(.enabled)
                }
                .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 4) {
                    InlineLabel("Destination", systemImage: "arrow.right.circle.fill")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(task.targetPath)
                        .font(.subheadline.monospaced())
                        .textSelection(.enabled)
                }
                .padding(.vertical, 2)
            }

            Section("Schedule & Status") {
                LabeledContent("Schedule", value: task.schedule)
                if let lastRun = task.lastRun {
                    LabeledContent("Last Run") {
                        Text(lastRun.formatted(.relative(presentation: .named)))
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Status")
                        Spacer()
                        RunStatusBadge(status: task.lastRunStatus)
                    }
                } else {
                    Text("No run history").foregroundStyle(.secondary)
                }
            }

            Section {
                Button {
                    onRun()
                } label: {
                    Label("Run Now", systemImage: "play.circle.fill")
                        .foregroundStyle(task.enabled ? .green : .secondary)
                }
                .requires("replication.run")
                .disabled(!task.enabled)
            }
        }
        .navigationTitle(task.name)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
    }
}

// MARK: - Cloud Sync Detail View
struct CloudSyncDetailView: View {
    let task: CloudSyncTask
    let onRun: () -> Void

    private func formatBytes(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .binary)
    }

    var body: some View {
        List {
            Section("Task") {
                LabeledContent("Description", value: task.description)
                LabeledContent("Provider", value: task.provider)
                LabeledContent("Direction", value: task.directionLabel)
                LabeledContent("Enabled", value: task.enabled ? "Yes" : "No")
            }

            Section("Path") {
                VStack(alignment: .leading, spacing: 4) {
                    InlineLabel("Local Path", systemImage: "folder.fill")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(task.path)
                        .font(.subheadline.monospaced())
                        .textSelection(.enabled)
                }
                .padding(.vertical, 2)
            }

            Section("Schedule & Status") {
                LabeledContent("Schedule", value: task.schedule)
                if let lastRun = task.lastRun {
                    LabeledContent("Last Run") {
                        Text(lastRun.formatted(.relative(presentation: .named)))
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Status")
                        Spacer()
                        RunStatusBadge(status: task.lastRunStatus)
                    }
                    if let bytes = task.bytesTransferred {
                        LabeledContent("Data Transferred", value: formatBytes(bytes))
                    }
                } else {
                    Text("No run history").foregroundStyle(.secondary)
                }
            }

            Section {
                Button {
                    onRun()
                } label: {
                    Label("Run Now", systemImage: "play.circle.fill")
                        .foregroundStyle(task.enabled ? .green : .secondary)
                }
                .requires("cloudsync.sync")
                .disabled(!task.enabled)
            }
        }
        .navigationTitle(task.description)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
    }
}

// MARK: - Task State Badge (prominent enabled/running/failed indicator)
private struct TaskStateBadge: View {
    let enabled: Bool
    let isRunning: Bool
    let lastStatus: TaskRunStatus

    var body: some View {
        if isRunning {
            InlineLabel("Running", systemImage: "arrow.clockwise.circle.fill")
                .font(.caption.bold())
                .foregroundStyle(.blue)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.blue.opacity(0.12), in: Capsule())
        } else if !enabled {
            InlineLabel("Disabled", systemImage: "pause.circle.fill")
                .font(.caption.bold())
                .foregroundStyle(.orange)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.orange.opacity(0.12), in: Capsule())
        } else if lastStatus == .failed {
            InlineLabel("Failed", systemImage: "xmark.circle.fill")
                .font(.caption.bold())
                .foregroundStyle(.red)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.red.opacity(0.12), in: Capsule())
        } else if lastStatus == .running {
            InlineLabel("Running", systemImage: "arrow.clockwise.circle.fill")
                .font(.caption.bold())
                .foregroundStyle(.blue)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.blue.opacity(0.12), in: Capsule())
        }
        // Success/unknown: show nothing (clean look)
    }
}

// MARK: - Snapshot Task Row
private struct SnapshotTaskRow: View {
    let task: SnapshotTask
    let isRunning: Bool
    let onEdit: () -> Void
    let onRun: () -> Void
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onEdit) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(task.dataset)
                                .font(.body.weight(.medium)).lineLimit(1)
                            Spacer()
                            TaskStateBadge(enabled: task.enabled, isRunning: isRunning, lastStatus: task.lastRunStatus)
                        }

                        HStack(spacing: 8) {
                            if task.recursive {
                                InlineLabel("Recursive", systemImage: "arrow.turn.down.right")
                                    .labelStyle(.titleOnly).font(.caption2).foregroundStyle(.blue)
                            }
                            Text("Keep \(task.lifetime)").font(.caption2).foregroundStyle(.secondary)
                        }

                        InlineLabel(task.schedule, systemImage: "clock")
                            .font(.caption2).foregroundStyle(.secondary).labelStyle(.titleAndIcon)

                        if let lastRun = task.lastRun {
                            Text("Last run \(lastRun.formatted(.relative(presentation: .named)))")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .requires("pool.snapshottask.update")

            if isRunning {
                ProgressView().controlSize(.small)
            } else if task.enabled {
                Button { onRun() } label: {
                    Image(systemName: "play.circle.fill").font(.title3).foregroundStyle(.green)
                }
                .requires("pool.snapshottask.run")
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, isCompactMode ? 0 : 4)
    }
}

// MARK: - Replication Row (compact, for list)
private struct ReplicationRow: View {
    let task: ReplicationTask
    let isRunning: Bool
    let onRun: () -> Void
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: task.direction == "PUSH" ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                        .font(.callout)
                        .foregroundStyle(task.direction == "PUSH" ? .blue : .green)
                    Text(task.name).font(.body.weight(.medium))
                    Spacer()
                    TaskStateBadge(enabled: task.enabled, isRunning: isRunning, lastStatus: task.lastRunStatus)
                }

                HStack(spacing: 4) {
                    Text(task.sourcePath)
                        .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary)
                    Text(task.targetPath)
                        .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                }

                HStack(spacing: 8) {
                    Text(task.transport)
                        .font(.caption2).foregroundStyle(.blue)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.blue.opacity(0.1), in: Capsule())
                    if let lastRun = task.lastRun {
                        Text("Last run \(lastRun.formatted(.relative(presentation: .named)))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }

            if isRunning {
                ProgressView().controlSize(.small)
            } else if task.enabled {
                Button { onRun() } label: {
                    Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.green)
                }
                .requires("replication.run")
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
    }
}

// MARK: - Cloud Sync Row (compact, for list)
private struct CloudSyncRow: View {
    let task: CloudSyncTask
    let isRunning: Bool
    let onRun: () -> Void
    let onAbort: () -> Void
    @Environment(\.isCompactMode) private var isCompactMode

    private func formatBytes(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .binary)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: task.directionIcon)
                .font(.title3)
                .foregroundStyle(task.direction == "PUSH" ? .blue : .green)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(task.description).font(.body.weight(.medium)).lineLimit(1)
                    Spacer()
                    TaskStateBadge(enabled: task.enabled, isRunning: isRunning, lastStatus: task.lastRunStatus)
                }

                HStack(spacing: 6) {
                    Text(task.directionLabel).font(.caption2).foregroundStyle(.secondary)
                    Text("·").foregroundStyle(.quaternary)
                    Text(task.provider).font(.caption2).foregroundStyle(.secondary)
                }

                if let lastRun = task.lastRun {
                    Text("Last run \(lastRun.formatted(.relative(presentation: .named)))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }

            if isRunning {
                ProgressView().controlSize(.small)
            } else if task.lastRunStatus == .running {
                Button { onAbort() } label: {
                    Image(systemName: "stop.circle.fill").font(.title2).foregroundStyle(.red)
                }
                .requires("cloudsync.sync")
                .buttonStyle(.plain)
                .accessibilityLabel("Abort sync")
            } else if task.enabled {
                Button { onRun() } label: {
                    Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.green)
                }
                .requires("cloudsync.sync")
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
    }
}

// MARK: - Rsync Row
private struct RsyncRow: View {
    let task: RsyncTask
    let isRunning: Bool
    let onEdit: () -> Void
    let onRun: () -> Void
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onEdit) {
                HStack(spacing: 12) {
                    Image(systemName: task.direction == "PUSH"
                          ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                        .font(.title3)
                        .foregroundStyle(task.direction == "PUSH" ? .purple : .teal)
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(task.path).font(.body.weight(.medium)).lineLimit(1)
                            Spacer()
                            TaskStateBadge(enabled: task.enabled, isRunning: isRunning, lastStatus: task.lastRunStatus)
                        }

                        HStack(spacing: 4) {
                            Text(task.remoteHost).font(.caption.monospaced()).foregroundStyle(.secondary)
                            Text(":").foregroundStyle(.tertiary)
                            Text(task.remotePath)
                                .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                        }

                        HStack(spacing: 8) {
                            InlineLabel(task.schedule, systemImage: "clock")
                                .font(.caption2).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
                            if task.remotePort != 22 {
                                Text("Port \(task.remotePort)").font(.caption2).foregroundStyle(.secondary)
                            }
                            if let lastRun = task.lastRun {
                                Text("Last run \(lastRun.formatted(.relative(presentation: .named)))")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .requires("rsynctask.update")

            if isRunning {
                ProgressView().controlSize(.small)
            } else if task.enabled {
                Button { onRun() } label: {
                    Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.green)
                }
                .requires("rsynctask.run")
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, isCompactMode ? 0 : 3)
    }
}

// MARK: - Scrub Row
private struct ScrubRow: View {
    let task: ScrubTask
    @Environment(\.isCompactMode) private var isCompactMode

    private func formatDuration(_ secs: TimeInterval) -> String {
        let s = Int(secs); if s < 60 { return "\(s)s" }
        let m = s / 60; let rem = s % 60
        return String(format: "%d:%02d", m, rem)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(.blue)
                Text(task.poolName).font(.body.weight(.medium))
                Spacer()
                if task.isRunning {
                    InlineLabel("Running", systemImage: "arrow.clockwise.circle.fill")
                        .font(.caption.bold()).foregroundStyle(.blue)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.blue.opacity(0.12), in: Capsule())
                } else {
                    RunStatusBadge(status: task.lastRunStatus)
                }
            }

            if task.isRunning, let pct = task.progress {
                VStack(alignment: .leading, spacing: 3) {
                    ProgressView(value: pct / 100).tint(.blue)
                    Text(String(format: "%.0f%% complete", pct))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 12) {
                InlineLabel(task.schedule, systemImage: "clock")
                    .font(.caption2).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
                if let run = task.lastRun {
                    Text("Last run \(run.formatted(.relative(presentation: .named)))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let dur = task.lastRunDuration {
                    Text("(\(formatDuration(dur)))").font(.caption2).foregroundStyle(.tertiary)
                }
            }

            if !task.enabled {
                InlineLabel("Disabled", systemImage: "pause.circle").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
    }
}

#Preview {
    DataProtectionView()
        .environment(DataProtectionViewModel())
        .environment(SettingsViewModel())
}
