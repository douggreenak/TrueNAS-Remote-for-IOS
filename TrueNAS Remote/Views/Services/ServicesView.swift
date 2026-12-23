import SwiftUI

struct ServicesView: View {
    let title: String
    /// Which of `tabs` to offer.
    let shown: [Int]
    @Environment(ServicesViewModel.self)  private var vm
    @Environment(SettingsViewModel.self)  private var settings
    @Environment(\.isCompactMode)        private var isCompactMode
    @State private var segment      = 0   // 0=Apps 1=Services 2=VMs
    @State private var searchText   = ""
    /// Once a panel index is inserted here it stays in the ZStack (hidden with
    /// opacity=0) so switching back to it is instant — no rebuild cost.
    @State private var builtSegments: Set<Int> = [0]

    @State private var appPage: AppPage?
    @State private var isEditingApps = false
    @State private var pending: PendingAction?
    private enum AppPage { case catalog, images, registries }

    /// One after another, so that a failure stops only its own app.
    private func confirmUpgrade(of apps: [InstalledApp]) {
        pending = PendingAction(title: "Upgrade Apps", target: apps.map(\.name).joined(separator: ", "),
                                effects: ["Each app stops for a short while.", "To read what changed first, upgrade them one at a time."], button: "Upgrade") {
            Task {
                var failed: [String] = []
                for app in apps {
                    do { try await TrueNASNetworkManager.shared.runJob("app.upgrade", JSONSerialization.data(withJSONObject: [app.id]), title: "Upgrade \(app.name)") }
                    catch { failed.append("\(app.name): \(error.localizedDescription)") }
                }
                if failed.isEmpty { Notices.shared.show("Apps upgraded") } else { vm.actionError = failed.joined(separator: "\n") }
                await vm.refresh(force: true)
            }
        }
    }

    // Apps tab is first (most commonly used feature in TrueNAS)
    private let tabs: [(label: String, icon: String)] = [
        ("Apps",     "square.grid.2x2.fill"),
        ("Daemons",  "gearshape.fill"),
        ("VMs",      "desktopcomputer"),
        ("Containers", "shippingbox"),
    ]

    init(title: String = "Services", shown: [Int] = Array(0..<4)) {
        self.title = title
        self.shown = shown
        _segment = State(initialValue: shown[0])
        _builtSegments = State(initialValue: [shown[0]])
    }

    var body: some View {
        tabContent
            .animation(.none, value: segment)   // instant content switch – no flicker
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
                    // Search bar only visible on the Services tab
                    if segment == 1 {
                        ListSearchBar(text: $searchText, prompt: "Search services")
                    }
                    Divider()
                }
            }
            .navigationTitle(title)
            .onChange(of: segment) { _, new in builtSegments.insert(new) }
            .opensRequestedTab(title: title, shown: shown, segment: $segment)
            .loadFailures(vm.failures, shownInPlace: ["services", "virtual machines", "apps", "containers"])
            .reload(on: "app.query", "vm.query", "service.query", "container.query") { await vm.refresh(force: true) }
            .accessNotice("service.control", "app.start", "vm.start")
            .toolbarTitleDisplayMode(.inline)
            .activityButton()
            .toolbar {
                if segment == 0 {
                    ToolbarItem(placement: .primaryAction) {
                        Menu("Manage Apps", systemImage: "ellipsis") {
                            Button("Install Apps", systemImage: "square.and.arrow.down") { appPage = .catalog }
                            let updates = vm.apps.filter(\.updateAvailable)
                            if !updates.isEmpty {
                                Button("Upgrade All (\(updates.count))", systemImage: "arrow.up.circle") { confirmUpgrade(of: updates) }.requires("app.upgrade")
                            }
                            Divider()
                            Button("Images", systemImage: "square.stack.3d.down.right") { appPage = .images }
                            Button("Registries", systemImage: "tray.full") { appPage = .registries }
                            Button("Settings", systemImage: "gearshape") { isEditingApps = true }.requires("docker.update")
                        }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if vm.isLoading { ProgressView().controlSize(.small) }
                }
            }
            .navigationDestination(item: $appPage) { page in
                switch page {
                case .catalog:    AppCatalogView { await vm.refresh(force: true) }
                case .images:     AppImagesView()
                case .registries: ObjectPage(type: .appRegistry) { AppRegistryFields(draft: $0, errors: $1) }
                }
            }
            .confirmation($pending)
            .sheet(isPresented: $isEditingApps) { AppSettingsForm { await vm.refresh(force: true) } }
            .task { await vm.refresh() }
            .errorAlert(Bindable(vm).actionError)
            .onChange(of: segment) { _, _ in searchText = "" }
    }

    @ViewBuilder private var tabContent: some View {
        ZStack {
            if builtSegments.contains(0) {
                appsList
                    .opacity(segment == 0 ? 1 : 0)
                    .allowsHitTesting(segment == 0)
            }
            if builtSegments.contains(1) {
                servicesList
                    .opacity(segment == 1 ? 1 : 0)
                    .allowsHitTesting(segment == 1)
            }
            if builtSegments.contains(2) {
                vmList
                    .opacity(segment == 2 ? 1 : 0)
                    .allowsHitTesting(segment == 2)
            }
            if builtSegments.contains(3) {
                containerList
                    .opacity(segment == 3 ? 1 : 0)
                    .allowsHitTesting(segment == 3)
            }
        }
    }

    // MARK: - Apps List
    private var appsList: some View {
        ItemList(items: vm.apps, failures: vm.failures, section: "apps",
                 empty: EmptyText("No Apps", icon: "square.grid.2x2", detail: "No apps installed."),
                 searchText: { [$0.name, $0.description] },
                 sorts: [.text("Name") { $0.name },
                         .text("Status") { $0.status.label }],
                 refresh: { await vm.refresh(force: true) }) { app in
            NavigationLink(destination: AppDetailView(app: app, vm: vm)) {
                AppListRow(app: app)
            }
        }
    }

    // MARK: - Services List
    private var filteredServices: [SystemService] {
        vm.services.filter { matches(searchText, in: [$0.displayName, $0.name]) }
    }

    private var servicesList: some View {
        ListState(isEmpty: vm.services.isEmpty, failures: vm.failures, sections: ["services"],
                  empty: EmptyText("No Services", icon: "gearshape", detail: "No system services found."),
                  refresh: { await vm.refresh(force: true) }) {
            List {
                let running = filteredServices.filter { $0.state == .running }
                let stopped = filteredServices.filter { $0.state != .running }
                if !running.isEmpty {
                    Section("Running (\(running.count))") {
                        ForEach(running) { svc in
                            ServiceRow(service: svc,
                                       isActing: vm.actingServiceIDs.contains(svc.id)) { action in
                                Haptics.impact(.medium)
                                Task { await vm.controlService(svc, action: action) }
                            }
                            .compactListRow(isCompactMode)
                        }
                    }
                }
                if !stopped.isEmpty {
                    Section("Stopped (\(stopped.count))") {
                        ForEach(stopped) { svc in
                            ServiceRow(service: svc,
                                       isActing: vm.actingServiceIDs.contains(svc.id)) { action in
                                Haptics.impact(.medium)
                                Task { await vm.controlService(svc, action: action) }
                            }
                            .compactListRow(isCompactMode)
                        }
                    }
                }
            }
            .overlay {
                if filteredServices.isEmpty { ContentUnavailableView.search(text: searchText) }
            }
        }
    }

    // MARK: - Containers List
    private var containerList: some View {
        ItemList(items: vm.containers, failures: vm.failures, section: "containers",
                 empty: EmptyText("No Containers", icon: "shippingbox", detail: "No containers configured."),
                 searchText: { [$0.name, $0.description] },
                 sorts: [.text("Name") { $0.name },
                         .text("Status") { $0.status.label }],
                 refresh: { await vm.refresh(force: true) }) { container in
            HStack(spacing: 12) {
                Image(systemName: "shippingbox.fill")
                    .foregroundStyle(container.status.color)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(container.name).font(.body.weight(.medium))
                    if !container.description.isEmpty {
                        Text(container.description).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(container.formattedMemory + (container.autostart ? " · Starts on boot" : ""))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Text(container.status.label).font(.caption).foregroundStyle(container.status.color)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - VMs List
    private var vmList: some View {
        ItemList(items: vm.vms, failures: vm.failures, section: "virtual machines",
                 empty: EmptyText("No Virtual Machines", icon: "desktopcomputer", detail: "No VMs configured."),
                 searchText: { [$0.name, $0.description] },
                 sorts: [.text("Name") { $0.name },
                         .text("Status") { $0.status.label }],
                 refresh: { await vm.refresh(force: true) }) { vm_ in
            NavigationLink(destination: VMDetailView(virtualMachine: vm_, servicesVM: vm)) {
                VMRow(vm: vm_,
                      isActing: vm.actingVMIDs.contains(vm_.id)) { action in
                    Haptics.impact(.medium)
                    Task { await vm.controlVM(vm_, action: action) }
                }
            }
        }
    }
}

// MARK: - App Icon helper (shared by list row and detail view)
struct AppIconView: View {
    let app: InstalledApp
    let cornerRadius: CGFloat

    var body: some View {
        if let urlString = app.iconURL, let url = URL(string: urlString) {
            CachedAsyncImage(url: url, placeholder: { fallback })
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        } else {
            fallback
        }
    }

    private var fallback: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius).fill(Color.accentColor.opacity(0.15))
            Image(systemName: "app.fill").foregroundStyle(Color.accentColor)
        }
    }
}

// MARK: - App List Row (compact)
struct AppListRow: View {
    let app: InstalledApp
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 14) {
            AppIconView(app: app, cornerRadius: 10)
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(app.name).font(.body.weight(.medium))
                    if app.updateAvailable {
                        Image(systemName: "arrow.up.circle.fill")
                            .foregroundStyle(.blue).font(.caption)
                    }
                }
                HStack(spacing: 8) {
                    Text("v\(app.version)").font(.caption).foregroundStyle(.secondary)
                    Circle().fill(app.status.color).frame(width: 6, height: 6)
                    Text(app.status.label).font(.caption).foregroundStyle(app.status.color)
                }
            }
            Spacer()
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
    }
}

// MARK: - App Detail View
struct AppDetailView: View {
    let app: InstalledApp
    let vm: ServicesViewModel
    @State private var pendingAction: String?
    @State private var showConfirm = false
    @State private var sheet: Sheet?
    @Environment(\.dismiss) private var dismiss
    private enum Sheet: Int, Identifiable { case edit, upgrade, rollback, delete; var id: Int { rawValue } }

    @State private var pending: PendingAction?

    private func confirmConversion() {
        pending = PendingAction(title: "Convert to Custom App", target: app.name,
                                effects: ["You can then edit its Compose file.", "The catalog no longer offers upgrades for it.", "This cannot be undone."], button: "Convert") {
            Task {
                do { try await TrueNASNetworkManager.shared.runJob("app.convert_to_custom", JSONSerialization.data(withJSONObject: [app.id]), title: "Convert \(app.name)") }
                catch { vm.actionError = error.localizedDescription }
                await vm.refresh(force: true)
            }
        }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    AppIconView(app: app, cornerRadius: 14)
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(app.name).font(.title2.bold())
                        HStack(spacing: 6) {
                            Circle().fill(app.status.color).frame(width: 8, height: 8)
                            Text(app.status.label)
                                .font(.subheadline).foregroundStyle(app.status.color)
                        }
                        Text("Version \(app.version)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Controls") {
                let isActing = vm.actingAppIDs.contains(app.id)
                if isActing {
                    HStack {
                        Spacer()
                        ProgressView().controlSize(.regular)
                        Spacer()
                    }
                    .padding(.vertical, 4)
                } else {
                    if app.status != .running {
                        Button {
                            Haptics.impact()
                            Task { await vm.controlApp(app, action: "start") }
                        } label: {
                            Label("Start App", systemImage: "play.fill")
                                .foregroundStyle(.green)
                        }
                    }
                    if app.status == .running {
                        Button {
                            pendingAction = "stop"; showConfirm = true
                        } label: {
                            Label("Stop App", systemImage: "stop.fill")
                                .foregroundStyle(.red)
                        }
                        Button {
                            pendingAction = "restart"; showConfirm = true
                        } label: {
                            Label("Restart App", systemImage: "arrow.clockwise")
                                .foregroundStyle(.orange)
                        }
                    }
                    if app.updateAvailable {
                        Button {
                            sheet = .upgrade
                        } label: {
                            Label("Upgrade", systemImage: "arrow.up.circle.fill")
                                .foregroundStyle(.blue)
                        }
                    }
                }
            }
            .requires("app.start")

            if !app.portals.isEmpty {
                Section("Web Portals") {
                    ForEach(Array(app.portals).sorted(by: { $0.key < $1.key }), id: \.key) { name, urlString in
                        if let url = URL(string: urlString) {
                            Link(destination: url) {
                                HStack {
                                    Label(name, systemImage: "safari.fill")
                                        .foregroundStyle(.blue)
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }

            if app.status == .running { AppStatsSection(appID: app.id) }

            if !app.containers.isEmpty {
                Section("Containers") {
                    ForEach(app.containers) { container in
                        NavigationLink { AppLogView(appID: app.id, container: container) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(container.serviceName)
                                Text("\(container.state.replacingOccurrences(of: "_", with: " ").capitalized), \(container.image)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .accessibilityHint("Shows its log")
                    }
                }
            }

            if let notes = app.notes, !notes.isEmpty {
                Section("Notes") {
                    Text((try? AttributedString(markdown: notes, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(notes))
                        .font(.callout).textSelection(.enabled)
                }
            }

            Section("Information") {
                LabeledContent("App ID", value: app.id)
                LabeledContent("Version", value: app.version)
                LabeledContent("Status", value: app.status.label)
                if !app.description.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Description").font(.caption).foregroundStyle(.secondary)
                        Text(app.description).font(.subheadline)
                    }
                    .padding(.vertical, 2)
                }
                if app.updateAvailable {
                    HStack {
                        Text("Update")
                        Spacer()
                        InlineLabel("Available", systemImage: "arrow.up.circle.fill")
                            .foregroundStyle(.blue).font(.subheadline)
                    }
                }
            }
        }
        .navigationTitle(app.name)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("App Actions", systemImage: "ellipsis") {
                    Button("Settings", systemImage: "gearshape") { sheet = .edit }
                    if !app.isCustom {
                        Button("Roll Back", systemImage: "arrow.uturn.backward") { sheet = .rollback }
                        Button("Convert to Custom App", systemImage: "doc.text") { confirmConversion() }
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { sheet = .delete }
                }
                .requires("app.update")
            }
        }
        .confirmation($pending)
        .sheet(item: $sheet) { sheet in
            let done: () async -> Void = { await vm.refresh(force: true) }
            switch sheet {
            case .edit where app.isCustom: CustomAppForm(app: app, done: done)
            case .edit:     AppConfigForm(subject: .edit(app), done: done)
            case .upgrade:  AppUpgradeForm(app: app, done: done)
            case .rollback: AppRollbackForm(app: app, done: done)
            case .delete:   AppDeleteForm(app: app) { await done(); if !vm.apps.contains(where: { $0.id == app.id }) { dismiss() } }
            }
        }
        .errorAlert(Bindable(vm).actionError)
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .tightTop()
        .confirmationDialog(
            pendingAction == "stop" ? "Stop \(app.name)?" : "Restart \(app.name)?",
            isPresented: $showConfirm,
            titleVisibility: .visible
        ) {
            if let a = pendingAction {
                Button(a == "stop" ? "Stop App" : "Restart App",
                       role: a == "stop" ? .destructive : .none) {
                    Haptics.warning()
                    Task { await vm.controlApp(app, action: a) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(pendingAction == "stop"
                 ? "Stopping \(app.name) will make its services unavailable."
                 : "Restarting \(app.name) will briefly interrupt its services.")
        }
    }
}

// MARK: - Service Row
private struct ServiceRow: View {
    let service: SystemService
    let isActing: Bool
    let action: (String) -> Void
    @State private var pendingAction: String?
    @State private var showConfirm = false
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(service.state.color)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(service.displayName).font(.body.weight(.medium))
                WrappingRow {
                    Text(service.state.label)
                        .font(.caption)
                        .foregroundStyle(service.state == .running ? Color.green : Color.secondary)
                    if service.startOnBoot {
                        InlineLabel("Auto-start", systemImage: "bolt.fill")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            controlMenu
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if service.state != .running {
                Button { action("start") } label: { Label("Start", systemImage: "play.fill") }
                .requires("service.control", service: service.name)
                    .tint(.green)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if service.state == .running {
                Button(role: .destructive) {
                    pendingAction = "stop"; showConfirm = true
                } label: { Label("Stop", systemImage: "stop.fill") }
                .requires("service.control", service: service.name)
                Button {
                    pendingAction = "restart"; showConfirm = true
                } label: { Label("Restart", systemImage: "arrow.clockwise") }
                .requires("service.control", service: service.name)
                .tint(.orange)
            }
        }
        .confirmationDialog(
            pendingAction == "stop"
                ? "Stop \(service.displayName)?"
                : "Restart \(service.displayName)?",
            isPresented: $showConfirm,
            titleVisibility: .visible
        ) {
            if let a = pendingAction {
                Button(a == "stop" ? "Stop Service" : "Restart Service",
                       role: a == "stop" ? .destructive : .none) { action(a) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(pendingAction == "stop"
                 ? "Stopping \(service.displayName) may interrupt active connections."
                 : "Restarting \(service.displayName) will briefly interrupt active connections.")
        }
    }

    private var controlMenu: some View {
        Group {
            if isActing {
                ProgressView().controlSize(.small)
            } else {
                Menu {
                    if service.state != .running {
                        Button { action("start") } label: { Label("Start", systemImage: "play.fill") }
                    }
                    if service.state == .running {
                        Button { pendingAction = "stop"; showConfirm = true } label: {
                            Label("Stop", systemImage: "stop.fill")
                        }
                        Button { pendingAction = "restart"; showConfirm = true } label: {
                            Label("Restart", systemImage: "arrow.clockwise")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(.secondary)
                }
                .requires("service.control", service: service.name)
            }
        }
    }
}

// MARK: - VM Row
private struct VMRow: View {
    let vm: VirtualMachine
    let isActing: Bool
    let action: (String) -> Void
    @State private var pendingAction: String?
    @State private var showConfirm = false
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(vm.status.color.opacity(0.12))
                    .frame(width: 34, height: 34)
                Image(systemName: vm.status.icon)
                    .foregroundStyle(vm.status.color)
                    .font(.system(size: 16))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.name).font(.body.weight(.medium))
                WrappingRow(spacing: 8) {
                    InlineLabel("\(vm.cpuCount) vCPU", systemImage: "cpu")
                        .font(.caption).foregroundStyle(.secondary)
                    InlineLabel(vm.formattedMemory, systemImage: "memorychip")
                        .font(.caption).foregroundStyle(.secondary)
                    if vm.status.isRunning, vm.uptime != nil {
                        Text(vm.formattedUptime)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.green)
                    }
                }
            }
            Spacer()
            controlMenu
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
        .swipeActions(edge: .leading) {
            Button { action("start") } label: { Label("Start", systemImage: "play.fill") }
            .requires("vm.start").tint(.green)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                pendingAction = "stop"; showConfirm = true
            } label: { Label("Stop", systemImage: "stop.fill") }
            .requires("vm.start")
        }
        .confirmationDialog(
            pendingAction == "stop" ? "Stop \(vm.name)?" : "Restart \(vm.name)?",
            isPresented: $showConfirm,
            titleVisibility: .visible
        ) {
            if let a = pendingAction {
                Button(a == "stop" ? "Stop VM" : "Restart VM",
                       role: a == "stop" ? .destructive : .none) { action(a) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var controlMenu: some View {
        Group {
            if isActing {
                ProgressView().controlSize(.small)
            } else {
                Menu {
                    if !vm.status.isRunning {
                        Button { action("start") } label: { Label("Start", systemImage: "play.fill") }
                    }
                    if vm.status.isRunning {
                        Button { pendingAction = "stop"; showConfirm = true } label: {
                            Label("Stop", systemImage: "stop.fill")
                        }
                        Button { pendingAction = "restart"; showConfirm = true } label: {
                            Label("Restart", systemImage: "arrow.clockwise")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(.secondary)
                }
                .requires("vm.start")
            }
        }
    }
}

// MARK: - VM Detail View
struct VMDetailView: View {
    let virtualMachine: VirtualMachine
    let servicesVM: ServicesViewModel
    @State private var pendingAction: String?
    @State private var showConfirm = false

    var body: some View {
        List {
            // Header
            Section {
                HStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(virtualMachine.status.color.opacity(0.15))
                            .frame(width: 60, height: 60)
                        Image(systemName: virtualMachine.status.icon)
                            .foregroundStyle(virtualMachine.status.color)
                            .font(.system(size: 28))
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(virtualMachine.name).font(.title2.bold())
                        HStack(spacing: 6) {
                            Circle().fill(virtualMachine.status.color).frame(width: 8, height: 8)
                            Text(virtualMachine.status.label)
                                .font(.subheadline).foregroundStyle(virtualMachine.status.color)
                        }
                        if virtualMachine.status.isRunning, virtualMachine.uptime != nil {
                            Text("Up \(virtualMachine.formattedUptime)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }

            // Controls
            Section("Controls") {
                let isActing = servicesVM.actingVMIDs.contains(virtualMachine.id)
                if isActing {
                    HStack { Spacer(); ProgressView().controlSize(.regular); Spacer() }
                        .padding(.vertical, 4)
                } else {
                    if !virtualMachine.status.isRunning {
                        Button {
                            Haptics.impact()
                            Task { await servicesVM.controlVM(virtualMachine, action: "start") }
                        } label: {
                            Label("Start VM", systemImage: "play.fill").foregroundStyle(.green)
                        }
                    }
                    if virtualMachine.status.isRunning {
                        Button { pendingAction = "stop"; showConfirm = true } label: {
                            Label("Stop VM", systemImage: "stop.fill").foregroundStyle(.red)
                        }
                        Button { pendingAction = "restart"; showConfirm = true } label: {
                            Label("Restart VM", systemImage: "arrow.clockwise").foregroundStyle(.orange)
                        }
                    }
                }
            }
            .requires("vm.start")

            // Resources
            Section("Resources") {
                LabeledContent("vCPUs", value: "\(virtualMachine.cpuCount)")
                LabeledContent("Memory", value: virtualMachine.formattedMemory)
                if let pid = virtualMachine.pid {
                    LabeledContent("PID", value: "\(pid)")
                }
            }

            // Configuration
            Section("Configuration") {
                LabeledContent("Bootloader", value: virtualMachine.bootloader)
                LabeledContent("Auto-start", value: virtualMachine.autostart ? "Yes" : "No")
            }

            // Description
            if !virtualMachine.description.isEmpty {
                Section("Description") {
                    Text(virtualMachine.description)
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(virtualMachine.name)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .errorAlert(Bindable(servicesVM).actionError)
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .tightTop()
        .confirmationDialog(
            pendingAction == "stop" ? "Stop \(virtualMachine.name)?" : "Restart \(virtualMachine.name)?",
            isPresented: $showConfirm,
            titleVisibility: .visible
        ) {
            if let a = pendingAction {
                Button(a == "stop" ? "Stop VM" : "Restart VM",
                       role: a == "stop" ? .destructive : .none) {
                    Haptics.warning()
                    Task { await servicesVM.controlVM(virtualMachine, action: a) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(pendingAction == "stop"
                 ? "Stopping \(virtualMachine.name) will terminate all running processes."
                 : "Restarting \(virtualMachine.name) will briefly interrupt all running processes.")
        }
    }
}

#Preview {
    ServicesView()
        .environment(ServicesViewModel())
        .environment(SettingsViewModel())
}
