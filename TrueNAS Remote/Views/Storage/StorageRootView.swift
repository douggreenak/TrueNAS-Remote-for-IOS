import SwiftUI

struct StorageRootView: View {
    let title: String
    /// Which of `tabs` to offer.
    let shown: [Int]
    @Environment(StorageViewModel.self)  private var vm
    @Environment(SettingsViewModel.self) private var settings
    @Environment(\.isCompactMode)        private var isCompactMode
    @State private var segment           = 0   // 0=Pools 1=Disks 2=Datasets
    @State private var collapsedDatasets : Set<String> = []
    @State private var builtSegments     : Set<Int>    = [0]
    @State private var isImporting       = false
    @State private var isCreating        = false

    private func allDatasetIDs(in datasets: [Dataset]) -> Set<String> {
        var result = Set<String>()
        for ds in datasets {
            result.insert(ds.id)
            result.formUnion(allDatasetIDs(in: ds.children))
        }
        return result
    }

    private let tabs: [(label: String, icon: String)] = [
        ("Pools",    "cylinder.split.1x2.fill"),
        ("Disks",    "internaldrive"),
        ("Datasets", "folder.fill"),
    ]

    init(title: String = "Storage", shown: [Int] = Array(0..<3)) {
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
            .loadFailures(vm.failures, shownInPlace: ["pools", "disks", "datasets"])
            .reload(on: "pool.query") { await vm.refresh(force: true) }
            .accessNotice("pool.scrub.scrub", "pool.snapshot.create", "pool.snapshot.delete")
            .toolbarTitleDisplayMode(.inline)
            .activityButton()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if vm.isBusy { ProgressView().controlSize(.small) }
                }
                if segment == 0 {
                    ToolbarItem(placement: .primaryAction) {
                        Menu("Add Pool", systemImage: "plus") {
                            Button("Create Pool", systemImage: "plus.square") { isCreating = true }.requires("pool.create")
                            Button("Import Pool", systemImage: "square.and.arrow.down") { isImporting = true }.requires("pool.import_pool")
                        }
                    }
                }
            }
            .sheet(isPresented: $isCreating) { PoolWizard(pool: nil, vm: vm) }
            .sheet(isPresented: $isImporting) { ImportPoolView(vm: vm) }
            .task { await vm.refresh() }
            .task(id: segment) {
                if segment == 2 { await vm.refreshDatasets() }
            }
            .errorAlert(Bindable(vm).errorMessage)
    }

    @ViewBuilder private var tabContent: some View {
        ZStack {
            if builtSegments.contains(0) {
                poolsList
                    .opacity(segment == 0 ? 1 : 0)
                    .allowsHitTesting(segment == 0)
            }
            if builtSegments.contains(1) {
                disksList
                    .opacity(segment == 1 ? 1 : 0)
                    .allowsHitTesting(segment == 1)
            }
            if builtSegments.contains(2) {
                datasetsList
                    .opacity(segment == 2 ? 1 : 0)
                    .allowsHitTesting(segment == 2)
            }
        }
    }

    // MARK: - Pools
    private var poolsList: some View {
        ItemList(items: vm.pools, failures: vm.failures, section: "pools",
                 empty: EmptyText("No Pools", icon: "externaldrive.badge.questionmark", detail: "No storage pools found."),
                 searchText: { [$0.name] },
                 sorts: [.text("Name") { $0.name },
                         .largest("Fullest") { $0.usedFraction }],
                 refresh: { await vm.refresh(force: true) }) { pool in
            NavigationLink(destination: PoolDetailView(pool: pool)) {
                PoolRow(pool: pool)
            }
        }
    }

    // MARK: - Disks
    private var disksList: some View {
        ItemList(items: vm.disks, failures: vm.failures, section: "disks",
                 empty: EmptyText("No Disks", icon: "internaldrive", detail: "No disk data available."),
                 searchText: { [$0.id, $0.model, $0.serial, $0.poolName ?? ""] },
                 sorts: [.text("Name") { $0.id },
                         .text("Pool") { $0.poolName ?? "\u{10FFFF}" },
                         .largest("Hottest") { $0.temperature ?? .min },
                         .largest("Size") { $0.size }],
                 refresh: { await vm.refresh(force: true) }) { disk in
            NavigationLink(destination: DiskDetailView(disk: disk)) {
                DiskListRow(disk: disk)
            }
        }
    }

    // MARK: - Datasets (with collapse/expand)
    private var datasetsList: some View {
        ListState(isEmpty: vm.datasets.isEmpty, failures: vm.failures, sections: ["datasets"],
                  empty: EmptyText("No Datasets", icon: "cylinder", detail: "No dataset data available."),
                  refresh: { await vm.refreshDatasets(force: true) }) {
            List {
                ForEach(vm.datasets) { ds in
                    DatasetTreeRow(dataset: ds, depth: 0, vm: vm,
                                   collapsed: $collapsedDatasets)
                        .compactListRow(isCompactMode)
                }
            }
            .tightTop()
            .onChange(of: vm.datasets.count) { _, newCount in
                guard newCount > 0 else { return }
                let currentIDs = allDatasetIDs(in: vm.datasets)
                if collapsedDatasets.isEmpty || collapsedDatasets.isDisjoint(with: currentIDs) {
                    collapsedDatasets = currentIDs
                }
            }
        }
    }
}

// MARK: - Pool Row
struct PoolRow: View {
    let pool: StoragePool
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        VStack(alignment: .leading, spacing: isCompactMode ? 5 : 10) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    name
                    Spacer()
                    HealthBadge(status: pool.status)
                }
                VStack(alignment: .leading, spacing: 6) {
                    name
                    HealthBadge(status: pool.status)
                }
            }
            CapacityBar(fraction: pool.usedFraction)
            HStack {
                Text("\(pool.formattedUsed) used")
                Spacer()
                Text(String(format: "%.1f%% · \(pool.formattedTotal)", pool.usedFraction * 100))
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, isCompactMode ? 0 : 4)
    }

    private var name: some View {
        HStack {
            Image(systemName: "cylinder.split.1x2.fill").foregroundStyle(pool.status.color)
            Text(pool.name).font(.body.weight(.semibold))
        }
    }
}

// MARK: - Disk List Row
struct DiskListRow: View {
    let disk: Disk
    /// Off where every disk is of the same pool.
    var showsPool = true
    @Environment(\.temperatureUnit) private var temperatureUnit
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "internaldrive")
                .foregroundStyle(statusColor)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 3) {
                WrappingRow {
                    Text(disk.id).font(.body.weight(.medium))
                    if !showsPool {
                        EmptyView()
                    } else if let pool = disk.poolName {
                        Text(pool)
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.blue.opacity(0.8), in: Capsule())
                    } else {
                        Text("Unallocated")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                    }
                }
                Text(disk.model).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                WrappingRow(spacing: 8) {
                    if disk.totalErrors > 0 {
                        InlineLabel("\(disk.totalErrors) error\(disk.totalErrors == 1 ? "" : "s")", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2).foregroundStyle(.orange)
                    }
                    if let temp = disk.temperature {
                        InlineLabel(temperatureUnit.format(temp), systemImage: "thermometer")
                            .font(.caption2).foregroundStyle(tempColor(temp))
                    }
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(formatBytes(disk.size)).font(.caption2).foregroundStyle(.secondary)
                if disk.smartStatus != .unknown {
                    InlineLabel(disk.smartStatus == .passed ? "SMART OK" : "SMART FAIL", systemImage: disk.smartStatus.icon)
                        .font(.caption2.bold())
                        .foregroundStyle(disk.smartStatus.color)
                }
            }
        }
        .padding(.vertical, isCompactMode ? 0 : 3)
    }

    private var statusColor: Color {
        if disk.totalErrors > 0 { return .orange }
        if disk.smartStatus == .failed { return .red }
        if disk.poolName != nil { return .blue }
        return .secondary
    }

    private func tempColor(_ t: Int) -> Color { t > 55 ? .red : t > 45 ? .orange : .secondary }

    private func formatBytes(_ b: Int64) -> String {
        let tb = Double(b) / 1e12; let gb = Double(b) / 1e9
        if tb >= 1 { return String(format: "%.1f TB", tb) }
        return String(format: "%.0f GB", gb)
    }
}

// MARK: - Dataset Tree Row (with collapse/expand)
struct DatasetTreeRow: View {
    let dataset: Dataset
    let depth: Int
    let vm: StorageViewModel
    @Binding var collapsed: Set<String>
    @Environment(\.isCompactMode) private var isCompactMode

    private var isCollapsed: Bool { collapsed.contains(dataset.id) }
    private var hasChildren: Bool { !dataset.children.isEmpty }

    var body: some View {
        // The row itself
        HStack(spacing: 0) {
            // Indentation for nested datasets
            if depth > 0 {
                Color.clear.frame(width: CGFloat(depth) * 20)
            }

            // Chevron toggle — visible only for datasets with children
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    if isCollapsed { collapsed.remove(dataset.id) }
                    else           { collapsed.insert(dataset.id) }
                }
            } label: {
                // A single glyph rotated (rather than crossfading between
                // chevron.right / chevron.down) so the spring animation reads
                // as one continuous turn instead of a fade-swap pop.
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
            }
            .buttonStyle(.plain)
            .opacity(hasChildren ? 1 : 0)

            NavigationLink(destination: DatasetDetailView(dataset: dataset, vm: vm)) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(iconColor.opacity(0.15))
                            .frame(width: 34, height: 34)
                        Image(systemName: iconName)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(iconColor)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(dataset.name)
                            .font(.body.weight(depth == 0 ? .semibold : .regular))
                            .lineLimit(1)
                        WrappingRow {
                            Text(formatBytes(dataset.usedBytes))
                                .font(.caption2).foregroundStyle(.secondary)
                            if dataset.snapshotCount > 0 {
                                HStack(spacing: 2) {
                                    Image(systemName: "camera.fill").font(.caption2)
                                    Text("\(dataset.snapshotCount)").font(.caption2)
                                }
                                .foregroundStyle(.secondary)
                            }
                            if case .encrypted(let locked) = dataset.encryption {
                                Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                                    .font(.caption2)
                                    .foregroundStyle(locked ? Color.red : Color.green)
                            }
                            if dataset.compressionRatio > 1.05 {
                                Text(String(format: "%.1fx", dataset.compressionRatio))
                                    .font(.caption2).foregroundStyle(.blue)
                                    .padding(.horizontal, 4).padding(.vertical, 1)
                                    .background(Color.blue.opacity(0.1), in: Capsule())
                            }
                        }
                    }
                    Spacer()
                }
                .padding(.vertical, isCompactMode ? 0 : 2)
            }
        }

        // Children (only shown when not collapsed)
        if hasChildren && !isCollapsed {
            ForEach(dataset.children) { child in
                DatasetTreeRow(dataset: child, depth: depth + 1, vm: vm, collapsed: $collapsed)
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private var iconName: String {
        if dataset.type == .volume { return "cylinder.split.1x2.fill" }
        if depth == 0 { return "externaldrive.fill" }
        let n = dataset.name.lowercased()
        if n.contains("media") || n.contains("movie") || n.contains("film") { return "film.stack" }
        if n.contains("tv") || n.contains("show") || n.contains("series") { return "tv.fill" }
        if n.contains("music") || n.contains("audio") { return "music.note" }
        if n.contains("photo") || n.contains("picture") || n.contains("image") { return "photo.on.rectangle.angled" }
        if n.contains("backup") || n.contains("archive") { return "archivebox.fill" }
        if n.contains("download") { return "arrow.down.circle.fill" }
        if n.contains("document") || n.contains("doc") { return "doc.fill" }
        if n.contains("data") { return "tablecells.fill" }
        if n.contains("app") || n.contains("vm") { return "app.fill" }
        if n.contains("log") { return "text.alignleft" }
        return "folder.fill"
    }

    private var iconColor: Color {
        if dataset.type == .volume { return .orange }
        if depth == 0 { return .gray }
        let n = dataset.name.lowercased()
        if n.contains("media") || n.contains("movie") || n.contains("film") { return .purple }
        if n.contains("tv") || n.contains("show") { return .indigo }
        if n.contains("music") || n.contains("audio") { return .pink }
        if n.contains("photo") || n.contains("picture") { return .green }
        if n.contains("backup") || n.contains("archive") { return .brown }
        if n.contains("download") { return .teal }
        if n.contains("data") { return .cyan }
        return .blue
    }

    private func formatBytes(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .binary)
    }
}

// MARK: - Disk Detail View
struct DiskDetailView: View {
    /// As it was when opened; `disk` follows later changes.
    let opened: Disk
    @Environment(StorageViewModel.self) private var vm
    @Environment(\.temperatureUnit) private var temperatureUnit
    @State private var editing: DiskSettings?
    @State private var isWiping = false
    @State private var lock: DriveLock?
    @State private var failures = LoadFailures()
    @State private var driveAction: DriveForm.Action?

    init(disk: Disk) { opened = disk }

    private var disk: Disk { vm.disks.first { $0.id == opened.id } ?? opened }

    var body: some View {
        List {
            Section("Identity") {
                LabeledContent("Device", value: disk.id)
                LabeledContent("Model", value: disk.model)
                LabeledContent("Serial", value: disk.serial)
                LabeledContent("Size", value: formatBytes(disk.size))
                if let settings = disk.settings {
                    if let type = settings.type {
                        LabeledContent("Type", value: [type, settings.bus, settings.rotationRate.map { "\($0) rpm" }]
                            .compactMap { $0 }.joined(separator: ", "))
                    }
                    if !settings.description.isEmpty { LabeledContent("Description", value: settings.description) }
                }
                LabeledContent("Pool", value: disk.poolName ?? "None")
            }

            if let settings = disk.settings {
                Section("Power") {
                    LabeledContent("Spin down after", value: DiskSettings.standbyTitle(settings.standby))
                    LabeledContent("Power management", value: settings.powerManagement == "DISABLED" ? "Off" : settings.powerManagement)
                }
            }

            if let lock {
                Section("Drive Encryption") {
                    LabeledContent("Status", value: lock.title)
                    if lock == .locked { Button("Unlock", systemImage: "lock.open") { driveAction = .unlock }.requires("disk.unlock_sed") }
                    if lock == .notSetUp { Button("Set Up", systemImage: "lock.badge.clock") { driveAction = .setUp }.requires("disk.setup_sed") }
                    if lock != .notSetUp, disk.poolName == nil {
                        DestructiveRow("Factory Reset", systemImage: "eraser") { driveAction = .reset }.requires("disk.reset_sed")
                    }
                }
            }

            Section("Health") {
                if disk.smartStatus != .unknown {
                    HStack {
                        Text("S.M.A.R.T.")
                        Spacer()
                        InlineLabel(disk.smartStatus.label, systemImage: disk.smartStatus.icon)
                            .foregroundStyle(disk.smartStatus.color)
                            .font(.caption.bold())
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(disk.smartStatus.color.opacity(0.1), in: Capsule())
                    }
                }
                if let temp = disk.temperature {
                    HStack {
                        Text("Temperature")
                        Spacer()
                        Text(temperatureUnit.format(temp))
                            .foregroundStyle(temp > 55 ? Color.red : temp > 45 ? Color.orange : Color.primary)
                            .fontWeight(temp > 45 ? .semibold : .regular)
                    }
                }
                HStack {
                    Text("Read Errors")
                    Spacer()
                    Text("\(disk.readErrors)")
                        .foregroundStyle(disk.readErrors > 0 ? Color.red : Color.secondary)
                        .fontWeight(disk.readErrors > 0 ? .semibold : .regular)
                }
                HStack {
                    Text("Write Errors")
                    Spacer()
                    Text("\(disk.writeErrors)")
                        .foregroundStyle(disk.writeErrors > 0 ? Color.red : Color.secondary)
                        .fontWeight(disk.writeErrors > 0 ? .semibold : .regular)
                }
                HStack {
                    Text("Checksum Errors")
                    Spacer()
                    Text("\(disk.checksumErrors)")
                        .foregroundStyle(disk.checksumErrors > 0 ? Color.orange : Color.secondary)
                        .fontWeight(disk.checksumErrors > 0 ? .semibold : .regular)
                }
            }

            Section {
                if let settings = disk.settings {
                    Button("Edit", systemImage: "pencil") { editing = settings }.requires("disk.update")
                }
                if disk.poolName == nil {
                    DestructiveRow("Wipe", systemImage: "eraser") { isWiping = true }
                    .requires("disk.wipe")
                }
            }
            .disabled(vm.isActing)

            if !disk.smartResults.isEmpty {
                Section("S.M.A.R.T. Results") {
                    ForEach(disk.smartResults) { result in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(result.testType.rawValue).font(.subheadline.weight(.medium))
                                Spacer()
                                Text(result.status == .passed ? "Passed" : "Failed")
                                    .font(.caption.bold())
                                    .foregroundStyle(result.status == .passed ? .green : .red)
                            }
                            if !result.description.isEmpty {
                                Text(result.description).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(disk.id)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .loadFailures(failures)
        .accessNotice("disk.update")
        .task(id: disk.settings?.isSelfEncrypting) { await loadLock() }
        .sheet(item: $driveAction, onDismiss: { Task { await loadLock() } }) { DriveForm(action: $0, disk: disk, vm: vm) }
        .sheet(isPresented: $isWiping) { WipeForm(disk: disk, vm: vm) }
        .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            if let editing { DiskForm(name: disk.id, settings: editing, vm: vm) }
        }
        .errorAlert(Bindable(vm).errorMessage)
    }
    private func loadLock() async {
        guard disk.settings?.isSelfEncrypting == true else { return }
        lock = failures.extra("the drive's lock", await attempt { try await TrueNASNetworkManager.shared.driveLock(name: disk.id) }) ?? nil
    }

    private func formatBytes(_ b: Int64) -> String {
        let tb = Double(b) / 1e12; let gb = Double(b) / 1e9
        if tb >= 1 { return String(format: "%.2f TB", tb) }
        return String(format: "%.1f GB", gb)
    }
}

/// Sets up, unlocks or resets a self-encrypting drive.
private struct DriveForm: View {
    enum Action: String, Identifiable { case setUp = "Set Up", unlock = "Unlock", reset = "Reset"; var id: String { rawValue } }
    let action: Action
    let disk: Disk
    let vm: StorageViewModel
    @State private var password = ""
    @State private var repeated = ""
    @State private var psid = ""

    private var canSubmit: Bool {
        switch action {
        case .setUp:  password == repeated
        case .unlock: true
        case .reset:  !psid.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    var body: some View {
        ServerForm(title: "\(action.rawValue) \(disk.id)", submitLabel: action.rawValue, shownFields: ["password", "psid"], canSubmit: canSubmit) {
            let network = TrueNASNetworkManager.shared
            let password = password.isEmpty ? nil : password
            switch action {
            case .setUp:  try await network.setUpDrive(name: disk.id, password: password); Notices.shared.show("\(disk.id) is set up")
            case .unlock: try await network.unlockDrive(name: disk.id, password: password); Notices.shared.show("\(disk.id) unlocked")
            case .reset:  try await vm.resetDrive(disk, psid: psid.trimmingCharacters(in: .whitespaces))
            }
        } fields: { errors in
            if action == .reset {
                Section {
                    ValidatedField(key: "psid", errors: errors) {
                        TextField("PSID", text: $psid)
                            .font(.body.monospaced())
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.characters)
                    }
                } footer: { Text("The PSID is printed on the drive\u{2019}s label. **Everything on the drive is lost**, and its password is removed.") }
            } else {
                Section {
                    ValidatedField(key: "password", errors: errors) {
                        SecureField("Password (optional)", text: $password).textContentType(action == .setUp ? .newPassword : .password)
                    }
                    if action == .setUp { SecureField("Repeat it", text: $repeated).textContentType(.newPassword) }
                } footer: {
                    Text(action == .setUp
                         ? "Leave it empty to use the server\u{2019}s password for such drives. A drive whose password is lost can only be reset, which erases it."
                         : "Leave it empty to use the password the server has saved.")
                }
            }
        }
    }
}

private struct WipeForm: View {
    let disk: Disk
    let vm: StorageViewModel
    @State private var mode = WipeMode.quick
    @State private var typed = ""

    var body: some View {
        ServerForm(title: "Wipe \(disk.id)", submitLabel: "Wipe", shownFields: [],
                   canSubmit: typed.trimmingCharacters(in: .whitespaces) == disk.id, isLong: true) {
            let job = try await vm.startWipe(disk, mode: mode)
            vm.runInBackground("Wipe \(disk.id)", done: "\(disk.id) wiped") { _ in job }
        } fields: { _ in
            Section {
                LabeledContent("Model", value: disk.model)
                LabeledContent("Serial", value: disk.serial)
                LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: disk.size, countStyle: .decimal))
            } footer: { Text("Everything on this disk is lost.").foregroundStyle(.red) }
            Section {
                Picker("Method", selection: $mode) { ForEach(WipeMode.allCases) { Text($0.title).tag($0) } }
            } footer: { Text(mode.effect) }
            Section("Type \(disk.id) to continue") {
                TextField(disk.id, text: $typed)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("confirmName")
            }
        }
    }
}

private struct DiskForm: View {
    let name: String
    let settings: DiskSettings
    let vm: StorageViewModel
    @State private var draft: DiskSettings

    init(name: String, settings: DiskSettings, vm: StorageViewModel) {
        self.name = name
        self.settings = settings
        self.vm = vm
        _draft = State(initialValue: settings)
    }

    var body: some View {
        ServerForm(title: "Edit \(name)", submitLabel: "Save", shownFields: ["description", "hddstandby", "advpowermgmt"],
                   canSubmit: draft != settings) {
            try await vm.updateDisk(settings, to: draft)
        } fields: { errors in
            Section {
                ValidatedField(key: "description", errors: errors) { TextField("Description", text: $draft.description) }
            }
            Section {
                ValidatedField(key: "hddstandby", errors: errors) {
                    Picker("Spin down after", selection: $draft.standby) {
                        ForEach(DiskSettings.standbyChoices, id: \.self) { Text(DiskSettings.standbyTitle($0)).tag($0) }
                    }
                }
                ValidatedField(key: "advpowermgmt", errors: errors) {
                    Picker("Power management", selection: $draft.powerManagement) {
                        ForEach(DiskSettings.powerChoices, id: \.self) { Text(DiskSettings.powerTitle($0)).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                }
            } footer: { Text("Spinning down saves power, but waking a disk takes several seconds and wears it slightly.") }
        }
    }
}

private extension SmartStatus {
    var label: String {
        switch self {
        case .passed:  return "Passed"
        case .failed:  return "Failed"
        case .unknown: return "Unknown"
        }
    }
}

// MARK: - Create Snapshot
private struct CreateSnapshotForm: View {
    let dataset: String
    let vm: StorageViewModel
    @State private var name = "manual-" + Date.now.formatted(.verbatim(
        "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)_\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))-\(minute: .twoDigits)",
        locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)))
    @State private var recursive = false

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        ServerForm(title: "Create Snapshot", submitLabel: "Create",
                   shownFields: ["name", "recursive"], canSubmit: !trimmed.isEmpty) {
            try await vm.createSnapshot(dataset: dataset, name: trimmed, recursive: recursive)
        } fields: { errors in
            LabeledContent("Dataset", value: dataset)
            ValidatedField(key: "name", errors: errors) {
                TextField("Name", text: $name)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .accessibilityIdentifier("snapshotName")
            }
            ValidatedField(key: "recursive", errors: errors) {
                Toggle("Include child datasets", isOn: $recursive)
            }
        }
    }
}

// MARK: - Dataset Detail View
struct DatasetDetailView: View {
    /// As it was when opened; `dataset` follows later changes.
    let opened: Dataset
    let vm: StorageViewModel
    @State private var form: DatasetForm.Mode?
    @Environment(\.dismiss) private var dismiss

    init(dataset: Dataset, vm: StorageViewModel) {
        opened = dataset
        self.vm = vm
    }

    private var dataset: Dataset { vm.dataset(id: opened.id) ?? opened }
    @State private var isChangingTier = false
    @State private var showSnapshot = false
    @State private var pending: PendingAction?

    var body: some View {
        List {
            Section("Properties") {
                LabeledContent("Path", value: dataset.id)
                LabeledContent("Type", value: dataset.type.label)
                LabeledContent("Used", value: formatBytes(dataset.usedBytes))
                LabeledContent("Available", value: formatBytes(dataset.availableBytes))
                LabeledContent("Compression", value: dataset.compressionRatio > 1.05
                    ? String(format: "%.2fx", dataset.compressionRatio) : "1.00x")
                LabeledContent("Dedup", value: dataset.deduplicationRatio > 1.05
                    ? String(format: "%.2fx", dataset.deduplicationRatio) : "Off")
                if !dataset.comments.isEmpty { LabeledContent("Comments", value: dataset.comments) }
            }

            Section {
                NavigationLink { SnapshotsView(dataset: dataset.id) } label: {
                    LabeledContent { Text("\(dataset.snapshotCount)") } label: { Label("Snapshots", systemImage: "camera") }
                }
                NavigationLink { EncryptionView(id: dataset.id) } label: {
                    LabeledContent { Text(dataset.encryption.isEncrypted && !dataset.encryption.isLocked ? "Unlocked" : dataset.encryption.label) }
                        label: { Label("Encryption", systemImage: "lock") }
                }
                if dataset.type == .filesystem {
                    NavigationLink { PermissionsView(dataset: dataset.id) } label: { Label("Permissions", systemImage: "person.badge.key") }
                        .disabled(dataset.encryption.isLocked)
                    NavigationLink { QuotasView(dataset: dataset.id) } label: {
                        Label("User and Group Quotas", systemImage: "chart.pie")
                    }
                }
                if let tier = dataset.tier {
                    Button { isChangingTier = true } label: {
                        LabeledContent { Text(tier.tierType.title) } label: { Label { Text("Storage Tier").foregroundStyle(Color.primary) } icon: { Image(systemName: "speedometer") } }
                    }
                    .disabled(tier.tierJob?.isActive == true)
                    .requires("zfs.tier.dataset_set_tier")
                    if let move = tier.tierJob, move.isActive {
                        LabeledContent("Moving data", value: move.status == "QUEUED" ? "Waiting" : "Running")
                        DestructiveRow("Stop Moving", systemImage: "stop") { Task { await vm.cancelTierMove(move.tierJobId) } }
                            .requires("zfs.tier.rewrite_job_cancel")
                    }
                }
            }

            Section("Actions") {
                Button("Create Snapshot", systemImage: "camera.badge.ellipsis") { showSnapshot = true }
                    .requires("pool.snapshot.create")
                if dataset.type == .filesystem {
                    Button("Add Dataset Inside", systemImage: "folder.badge.plus") { form = .create(parent: dataset) }
                        .requires("pool.dataset.create")
                }
                Button("Edit", systemImage: "pencil") { form = .edit(dataset) }
                    .requires("pool.dataset.update")
                // The top dataset goes with its pool.
                if dataset.depth > 0 {
                    DestructiveRow("Delete", systemImage: "trash") { Task { await prepareDeletion() } }
                        .requires("pool.dataset.delete")
                }
            }
            .disabled(vm.isActing)
        }
        .navigationTitle(dataset.name)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .listStyle(.insetGrouped)
        .refreshable { await vm.refreshDatasets(force: true) }
        .accessNotice("pool.snapshot.create", "pool.dataset.update")
        .sheet(isPresented: Binding(get: { form != nil }, set: { if !$0 { form = nil } })) {
            if let form { DatasetForm(mode: form, vm: vm) }
        }
        .sheet(isPresented: $isChangingTier) {
            if let tier = dataset.tier { TierForm(dataset: dataset, current: tier.tierType, vm: vm) }
        }
        .sheet(isPresented: $showSnapshot) {
            CreateSnapshotForm(dataset: dataset.id, vm: vm)
        }
        .confirmation($pending)
        .errorAlert(Bindable(vm).errorMessage)
    }

    /// Lists what depends on the dataset before asking.
    private func prepareDeletion() async {
        let dataset = dataset
        let effects = await vm.deletionEffects(of: dataset)
        pending = PendingAction(title: "Delete Dataset", target: dataset.id, requiresName: true,
                                effects: effects, button: "Delete Dataset") {
            Task { if await vm.deleteDataset(dataset) { dismiss() } }
        }
    }

    private func formatBytes(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .binary)
    }
}

private struct TierForm: View {
    let dataset: Dataset
    let current: DatasetTier.Kind
    let vm: StorageViewModel
    @State private var kind: DatasetTier.Kind
    @State private var movesExisting = false

    init(dataset: Dataset, current: DatasetTier.Kind, vm: StorageViewModel) {
        self.dataset = dataset
        self.current = current
        self.vm = vm
        _kind = State(initialValue: current)
    }

    var body: some View {
        ServerForm(title: "Storage Tier", submitLabel: "Save", shownFields: [], canSubmit: kind != current || movesExisting) {
            try await vm.setTier(dataset, kind, moveExisting: movesExisting)
        } fields: { _ in
            Section {
                Picker("Tier", selection: $kind) { ForEach(DatasetTier.Kind.allCases) { Text($0.title).tag($0) } }
            } footer: { Text("Performance keeps files on the pool\u{2019}s fast metadata devices, Regular on its data disks.") }
            Section {
                Toggle("Move existing data too", isOn: $movesExisting)
            } footer: { Text(movesExisting ? "Every file is rewritten in the background, which can take hours." : "Only files written from now on go to the chosen tier.") }
        }
    }
}

#Preview {
    StorageRootView()
        .environment(StorageViewModel())
        .environment(SettingsViewModel())
}
