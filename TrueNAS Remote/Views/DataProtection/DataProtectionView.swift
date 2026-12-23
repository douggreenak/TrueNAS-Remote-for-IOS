import SwiftUI

struct DataProtectionView: View {
    @Environment(DataProtectionViewModel.self) private var vm
    @Environment(SettingsViewModel.self)       private var settings
    @Environment(\.isCompactMode)              private var isCompactMode
    @State private var segment       = 0  // 0=Snapshots 1=Replication 2=Cloud 3=Rsync 4=Scrub
    @State private var builtSegments : Set<Int> = [0]

    private let tabs: [(label: String, icon: String)] = [
        ("Snapshots",   "camera.badge.clock"),
        ("Replication", "arrow.triangle.2.circlepath"),
        ("Cloud Sync",  "cloud.fill"),
        ("Rsync",       "arrow.left.arrow.right"),
        ("Scrub",       "sparkles"),
    ]

    var body: some View {
        tabContent
            .animation(.none, value: segment)   // instant switch, no flicker
            .onKeyPress(.leftArrow) {
                guard segment > 0 else { return .ignored }
                segment -= 1; return .handled
            }
            .onKeyPress(.rightArrow) {
                guard segment < tabs.count - 1 else { return .ignored }
                segment += 1; return .handled
            }
            .pageLoading(vm.isLoading && allEmpty)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    tabBar
                    Divider()
                }
            }
            .navigationTitle("Data Protection")
            .loadFailures(vm.failures)
            .accessNotice("pool.snapshottask.run", "replication.run", "cloudsync.sync", "rsynctask.run")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if vm.isLoading { ProgressView().controlSize(.small) }
                }
            }
            .task { await vm.refresh() }
            .alert("Error", isPresented: .constant(vm.errorMessage != nil)) {
                Button("OK") { vm.errorMessage = nil }
            } message: { Text(vm.errorMessage ?? "") }
    }

    private var allEmpty: Bool {
        vm.snapshotTasks.isEmpty && vm.replication.isEmpty &&
        vm.cloudSync.isEmpty    && vm.rsyncTasks.isEmpty  &&
        vm.scrubTasks.isEmpty
    }

    // MARK: - Tab Bar
    private var tabBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(tabs.indices, id: \.self) { i in
                        Button { builtSegments.insert(i); segment = i } label: {
                            VStack(spacing: 4) {
                                HStack(spacing: 5) {
                                    Image(systemName: tabs[i].icon).font(.caption2)
                                    Text(tabs[i].label)
                                        .font(.subheadline.weight(segment == i ? .semibold : .regular))
                                }
                                .foregroundStyle(segment == i ? .primary : .secondary)
                                .padding(.horizontal, 14).padding(.vertical, 11)

                                RoundedRectangle(cornerRadius: 2)
                                    .fill(segment == i ? Color.accentColor : Color.clear)
                                    .frame(height: 3)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(i)
                    }
                }
                .padding(.horizontal, 12)
                .animation(.spring(response: 0.3, dampingFraction: 0.75), value: segment)
            }
            .onChange(of: segment) { _, new in
                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                    proxy.scrollTo(new, anchor: .center)
                }
            }
        }
        .padding(.vertical, 2)
        .background(.bar)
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
        }
    }

    // MARK: - Snapshot Tasks
    private var snapshotsList: some View {
        Group {
            if vm.isLoading && vm.snapshotTasks.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.snapshotTasks.isEmpty {
                ContentUnavailableView("No Snapshot Tasks",
                    systemImage: "camera.badge.clock",
                    description: Text("No periodic snapshot tasks configured."))
            } else {
                List(vm.snapshotTasks) { task in
                    SnapshotTaskRow(task: task,
                                   isRunning: vm.runningIDs.contains(task.id)) {
                        Haptics.impact()
                        Task { await vm.runSnapshotTask(task) }
                    }
                    .compactListRow(isCompactMode)
                }
                .listStyle(.insetGrouped)
                .refreshable { await vm.refresh(force: true) }
            }
        }
    }

    // MARK: - Replication (tappable for detail)
    private var replicationList: some View {
        Group {
            if vm.isLoading && vm.replication.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.replication.isEmpty {
                ContentUnavailableView("No Replication Tasks",
                    systemImage: "arrow.triangle.2.circlepath",
                    description: Text("No replication tasks configured."))
            } else {
                List(vm.replication) { task in
                    NavigationLink(destination: ReplicationDetailView(task: task) {
                        Haptics.impact()
                        Task { await vm.runReplication(task) }
                    }) {
                        ReplicationRow(task: task,
                                       isRunning: vm.runningIDs.contains(task.id)) {
                            Haptics.impact()
                            Task { await vm.runReplication(task) }
                        }
                    }
                    .compactListRow(isCompactMode)
                }
                .listStyle(.insetGrouped)
                .refreshable { await vm.refresh(force: true) }
            }
        }
    }

    // MARK: - Cloud Sync (tappable for detail)
    private var cloudSyncList: some View {
        Group {
            if vm.isLoading && vm.cloudSync.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.cloudSync.isEmpty {
                ContentUnavailableView("No Cloud Sync Tasks",
                    systemImage: "cloud.fill",
                    description: Text("No cloud sync tasks configured."))
            } else {
                List(vm.cloudSync) { task in
                    NavigationLink(destination: CloudSyncDetailView(task: task) {
                        Haptics.impact()
                        Task { await vm.runCloudSync(task) }
                    }) {
                        CloudSyncRow(task: task,
                                     isRunning: vm.runningIDs.contains(task.id),
                                     onRun: {
                                         Haptics.impact()
                                         Task { await vm.runCloudSync(task) }
                                     },
                                     onAbort: { Task { await vm.abortCloudSync(task) } })
                    }
                    .compactListRow(isCompactMode)
                }
                .listStyle(.insetGrouped)
                .refreshable { await vm.refresh(force: true) }
            }
        }
    }

    // MARK: - Rsync
    private var rsyncList: some View {
        Group {
            if vm.isLoading && vm.rsyncTasks.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.rsyncTasks.isEmpty {
                ContentUnavailableView("No Rsync Tasks",
                    systemImage: "arrow.left.arrow.right",
                    description: Text("No rsync tasks configured."))
            } else {
                List(vm.rsyncTasks) { task in
                    RsyncRow(task: task,
                             isRunning: vm.runningIDs.contains(task.id)) {
                        Haptics.impact()
                        Task { await vm.runRsync(task) }
                    }
                    .compactListRow(isCompactMode)
                }
                .listStyle(.insetGrouped)
                .refreshable { await vm.refresh(force: true) }
            }
        }
    }

    // MARK: - Scrub
    private var scrubList: some View {
        Group {
            if vm.isLoading && vm.scrubTasks.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.scrubTasks.isEmpty {
                ContentUnavailableView("No Scrub Tasks",
                    systemImage: "sparkles",
                    description: Text("No scrub tasks configured."))
            } else {
                List(vm.scrubTasks) { task in
                    ScrubRow(task: task)
                        .compactListRow(isCompactMode)
                }
                .listStyle(.insetGrouped)
                .refreshable { await vm.refresh(force: true) }
            }
        }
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
                    Label("Source", systemImage: task.direction == "PUSH"
                          ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(task.sourcePath)
                        .font(.subheadline.monospaced())
                        .textSelection(.enabled)
                }
                .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 4) {
                    Label("Destination", systemImage: "arrow.right.circle.fill")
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
                    Label("Local Path", systemImage: "folder.fill")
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
            Label("Running", systemImage: "arrow.clockwise.circle.fill")
                .font(.caption.bold())
                .foregroundStyle(.blue)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.blue.opacity(0.12), in: Capsule())
        } else if !enabled {
            Label("Disabled", systemImage: "pause.circle.fill")
                .font(.caption.bold())
                .foregroundStyle(.orange)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.orange.opacity(0.12), in: Capsule())
        } else if lastStatus == .failed {
            Label("Failed", systemImage: "xmark.circle.fill")
                .font(.caption.bold())
                .foregroundStyle(.red)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.red.opacity(0.12), in: Capsule())
        } else if lastStatus == .running {
            Label("Running", systemImage: "arrow.clockwise.circle.fill")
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
    let onRun: () -> Void
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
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
                        Label("Recursive", systemImage: "arrow.turn.down.right")
                            .labelStyle(.titleOnly).font(.caption2).foregroundStyle(.blue)
                    }
                    Text("Keep \(task.lifetime)").font(.caption2).foregroundStyle(.secondary)
                }

                Label(task.schedule, systemImage: "clock")
                    .font(.caption2).foregroundStyle(.secondary).labelStyle(.titleAndIcon)

                if let lastRun = task.lastRun {
                    Text("Last: \(lastRun, style: .relative) ago")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }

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
                        Text("Last: \(lastRun, style: .relative) ago")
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
                    Text("Last: \(lastRun, style: .relative) ago")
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
    let onRun: () -> Void
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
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
                    Label(task.schedule, systemImage: "clock")
                        .font(.caption2).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
                    if task.remotePort != 22 {
                        Text("Port \(task.remotePort)").font(.caption2).foregroundStyle(.secondary)
                    }
                    if let lastRun = task.lastRun {
                        Text("Last: \(lastRun, style: .relative) ago")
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
                    Label("Running", systemImage: "arrow.clockwise.circle.fill")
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
                Label(task.schedule, systemImage: "clock")
                    .font(.caption2).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
                if let run = task.lastRun {
                    Text("Last: \(run, style: .relative) ago")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let dur = task.lastRunDuration {
                    Text("(\(formatDuration(dur)))").font(.caption2).foregroundStyle(.tertiary)
                }
            }

            if !task.enabled {
                Label("Disabled", systemImage: "pause.circle").font(.caption2).foregroundStyle(.secondary)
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
