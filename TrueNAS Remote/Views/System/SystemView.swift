import SwiftUI

struct SystemView: View {
    let title: String
    /// Which of `tabs` to offer.
    let shown: [Int]
    @State private var pending: PendingAction?
    @State private var accountSheet: AccountSheet?
    @State private var accountPage: AccountPage?

    private enum AccountSheet: Identifiable {
        case user, group(TrueNASGroup?)
        var id: Int { if case .group(let group) = self { group?.id ?? -1 } else { -2 } }
    }
    @State private var isAddingCloud = false
    private enum AccountPage { case privileges, keys }
    @Environment(SystemViewModel.self)     private var vm
    @Environment(DashboardViewModel.self)  private var dashboard
    @Environment(SettingsViewModel.self)   private var settings
    @Environment(\.isCompactMode)          private var isCompactMode
    @State private var segment       = 0  // 0=Alerts 1=Boot 2=Users 3=Certs 4=Audit 5=Update 6=Directory 7=SSH 8=Cloud
    @State private var builtSegments : Set<Int> = [0]

    private let tabs: [(label: String, icon: String)] = [
        ("Alerts",    "bell.fill"),
        ("Boot Envs", "cylinder.fill"),
        ("Users",     "person.2.fill"),
        ("Certs",     "lock.shield.fill"),
        ("Audit",     "doc.text.magnifyingglass"),
        ("Update",    "arrow.up.circle.fill"),
        ("Directory", "person.2.badge.gearshape.fill"),
        ("SSH",       "terminal.fill"),
        ("Cloud",     "cloud.fill"),
    ]

    init(title: String = "System", shown: [Int] = Array(0..<6)) {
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
                        SegmentBar(tabs: tabs, shown: shown, selection: $segment) { i in
                            if i == 0 && vm.criticalCount > 0 {
                                Text("\(vm.criticalCount)")
                                    .font(.caption2.bold()).foregroundStyle(.white)
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(Color.red, in: Capsule())
                            }
                            if i == 5 && dashboard.availableUpdate != nil {
                                Circle().fill(Color.blue).frame(width: 7, height: 7)
                            }
                        }
                    }
                    Divider()
                }
            }
            .navigationTitle(title)
            .onChange(of: segment) { _, new in builtSegments.insert(new) }
            .opensRequestedTab(title: title, shown: shown, segment: $segment)
            .loadFailures(vm.failures, shownInPlace: ["alerts", "boot environments", "certificates", "the audit log"])
            .accessNotice("alert.dismiss", "boot.environment.activate")
            .confirmation($pending)
            .toolbarTitleDisplayMode(.inline)
            .activityButton()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if vm.isLoading { ProgressView().controlSize(.small) }
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if segment == 8 {
                        Button("Add Cloud Credential", systemImage: "plus") { isAddingCloud = true }.requires("cloudsync.credentials.create")
                    }
                    if segment == 2 {
                        Menu("Manage Accounts", systemImage: "ellipsis") {
                            Button("Add User", systemImage: "person.badge.plus") { accountSheet = .user }.requires("user.create")
                            Button("Add Group", systemImage: "person.3") { accountSheet = .group(nil) }.requires("group.create")
                            Divider()
                            Button("Privileges", systemImage: "person.badge.key") { accountPage = .privileges }
                            Button("API Keys", systemImage: "key") { accountPage = .keys }
                        }
                    }
                }
            }
            .sheet(item: $accountSheet) { sheet in
                let refresh: () async -> Void = { await vm.refresh(force: true) }
                switch sheet {
                case .user:
                    ObjectForm(type: .user(lockout), object: nil, saved: refresh) { UserFields(draft: $0, errors: $1, groups: vm.groups, isMe: false) }
                case .group(let group):
                    ObjectForm(type: .group(lockout), object: group?.settings, saved: refresh) { GroupFields(draft: $0, errors: $1, users: vm.users) }
                }
            }
            .navigationDestination(item: $accountPage) { page in
                switch page {
                case .privileges: ObjectPage(type: .privilege(lockout)) { PrivilegeFields(draft: $0, errors: $1, groups: vm.groups) }
                case .keys:       ObjectPage(type: .apiKey(lockout)) { APIKeyFields(draft: $0, errors: $1) }
                }
            }
            .task { await vm.refresh() }
            .errorAlert(Bindable(vm).errorMessage)
    }

    @ViewBuilder private var tabContent: some View {
        ZStack {
            if builtSegments.contains(0) {
                AlertsList().opacity(segment == 0 ? 1 : 0).allowsHitTesting(segment == 0)
            }
            if builtSegments.contains(1) {
                bootEnvsView.opacity(segment == 1 ? 1 : 0).allowsHitTesting(segment == 1)
            }
            if builtSegments.contains(2) {
                usersView.opacity(segment == 2 ? 1 : 0).allowsHitTesting(segment == 2)
            }
            if builtSegments.contains(3) {
                certsView.opacity(segment == 3 ? 1 : 0).allowsHitTesting(segment == 3)
            }
            if builtSegments.contains(4) {
                auditView.opacity(segment == 4 ? 1 : 0).allowsHitTesting(segment == 4)
            }
            if builtSegments.contains(5) {
                updateView.opacity(segment == 5 ? 1 : 0).allowsHitTesting(segment == 5)
            }
            if builtSegments.contains(6) {
                DirectoryServicesView(lockout: lockout).opacity(segment == 6 ? 1 : 0).allowsHitTesting(segment == 6)
            }
            if builtSegments.contains(7) {
                SSHView().opacity(segment == 7 ? 1 : 0).allowsHitTesting(segment == 7)
            }
            if builtSegments.contains(8) {
                ObjectPage(type: .cloudCredential, isAdding: $isAddingCloud) { CloudCredentialFields(draft: $0, errors: $1) }
                    .opacity(segment == 8 ? 1 : 0).allowsHitTesting(segment == 8)
            }
        }
    }

    // MARK: - Boot Environments
    private var bootEnvsView: some View {
        ItemList(items: vm.bootEnvironments, failures: vm.failures, section: "boot environments",
                 empty: EmptyText("No Boot Environments", icon: "externaldrive.badge.timemachine", detail: "No boot environments found."),
                 searchText: { [$0.name] },
                 sorts: [.newest("Newest") { $0.created },
                         .text("Name") { $0.name },
                         .largest("Size") { $0.size }],
                 refresh: { await vm.refresh(force: true) }) { env in
            BootEnvRow(env: env,
                       isActivating: vm.activatingEnvID == env.id) {
                pending = PendingAction(
                    title: "Activate", target: env.name,
                    effects: ["The system starts from this boot environment at the next reboot.",
                              "Settings changed since it was created do not carry back."],
                    button: "Activate at Next Boot") { Task { await vm.activateBootEnv(env) } }
            }
            .requires("boot.environment.activate")
        }
    }

    // MARK: - Users & Groups
    private var lockout: LockoutGuard {
        let server = settings.connection
        return LockoutGuard(username: AccountAccess.shared.username, usesPassword: server.usesPassword,
                            keyID: LockoutGuard.keyID(of: server.apiKey), users: vm.users, groups: vm.groups)
    }

    private func confirmDeletion(of group: TrueNASGroup) {
        let type = ObjectType.group(lockout)
        if let problem = type.refusal(group.settings, nil) { vm.errorMessage = problem; return }
        pending = PendingAction(title: "Delete Group", target: group.name, effects: type.deletionEffects(group.settings), button: "Delete Group") {
            Task {
                do {
                    try await TrueNASNetworkManager.shared.remove("group.delete", id: Int(group.recordID))
                    Notices.shared.show("\(group.name) deleted")
                } catch { vm.errorMessage = error.localizedDescription }
                await vm.refresh(force: true)
            }
        }
    }

    private var usersView: some View {
        ListState(isEmpty: vm.users.isEmpty && vm.groups.isEmpty, failures: vm.failures, sections: ["users", "groups"],
                  empty: EmptyText("No Users", icon: "person.2", detail: "No users or groups found."),
                  refresh: { await vm.refresh(force: true) }) {
            List {
                let regularUsers = vm.users.filter { !$0.builtIn }
                let builtinUsers = vm.users.filter { $0.builtIn }
                if !regularUsers.isEmpty {
                    Section("Users (\(regularUsers.count))") {
                        ForEach(regularUsers) { user in
                            NavigationLink { UserDetailView(id: user.id, lockout: lockout) } label: { UserRow(user: user) }
                                .compactListRow(isCompactMode)
                        }
                    }
                }
                if !builtinUsers.isEmpty {
                    Section("Built-in Users (\(builtinUsers.count))") {
                        ForEach(builtinUsers) { user in
                            NavigationLink { UserDetailView(id: user.id, lockout: lockout) } label: { UserRow(user: user) }
                                .compactListRow(isCompactMode)
                        }
                    }
                }
                let regularGroups = vm.groups.filter { !$0.builtIn }
                let builtinGroups = vm.groups.filter { $0.builtIn }
                if !regularGroups.isEmpty {
                    Section("Groups (\(regularGroups.count))") {
                        ForEach(regularGroups) { group in
                            Button { accountSheet = .group(group) } label: { GroupRow(group: group) }
                                .foregroundStyle(Color.primary)
                                .requires("group.update")
                                .swipeActions {
                                    if !group.builtIn {
                                        Button("Delete", systemImage: "trash", role: .destructive) { confirmDeletion(of: group) }.requires("group.delete")
                                    }
                                }
                                .compactListRow(isCompactMode)
                        }
                    }
                }
                if !builtinGroups.isEmpty {
                    Section("Built-in Groups (\(builtinGroups.count))") {
                        ForEach(builtinGroups) { group in
                            Button { accountSheet = .group(group) } label: { GroupRow(group: group) }
                                .foregroundStyle(Color.primary)
                                .requires("group.update")
                                .swipeActions {
                                    if !group.builtIn {
                                        Button("Delete", systemImage: "trash", role: .destructive) { confirmDeletion(of: group) }.requires("group.delete")
                                    }
                                }
                                .compactListRow(isCompactMode)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Certificates
    private var certsView: some View {
        ItemList(items: vm.certificates, failures: vm.failures, section: "certificates",
                 empty: EmptyText("No Certificates", icon: "lock.shield", detail: "No certificates installed."),
                 searchText: { [$0.name, $0.commonName, $0.issuer] + $0.san },
                 sorts: [.text("Name") { $0.name },
                         SortOption(name: "Expires First") { ($0.until ?? .distantFuture) < ($1.until ?? .distantFuture) }],
                 refresh: { await vm.refresh(force: true) }) { cert in
            CertRow(cert: cert)
        }
    }

    // MARK: - Audit Log
    private var auditView: some View {
        AuditLogView(entries: vm.auditLog, failures: vm.failures) { await vm.refresh(force: true) }
    }

    // MARK: - Update
    private var updateView: some View {
        List {
            Section("Current Installation") {
                LabeledContent("Version", value: dashboard.systemInfo.version)
                LabeledContent("Hostname", value: dashboard.systemInfo.hostname)
                LabeledContent("Platform", value: dashboard.systemInfo.platform)
                LabeledContent("Serial", value: dashboard.systemInfo.serialNumber)
            }

            Section("Update Status") {
                switch dashboard.update {
                case .unknown:
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Checking for updates…").foregroundStyle(.secondary)
                    }
                case .current:
                    updateRow("checkmark.circle.fill", .green, "Up to date", "No updates available")
                case .available(let version):
                    updateRow("arrow.up.circle.fill", .blue, "Update Available", version)
                    Text("Updates must be applied from the TrueNAS web interface.")
                        .font(.caption).foregroundStyle(.secondary)
                case .failed(let reason):
                    updateRow("exclamationmark.triangle.fill", .orange, "Could not check for updates", reason)
                    Button("Try Again") { Task { await dashboard.checkForUpdate(force: true) } }
                }
            }

            Section("Release Notes") {
                Text("Visit the TrueNAS documentation for full release notes and upgrade instructions.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .task(id: segment) { if segment == 5 { await dashboard.checkForUpdate() } }
        .refreshable { await dashboard.checkForUpdate(force: true) }
    }

    private func updateRow(_ icon: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(color).font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Boot Env Row
private struct BootEnvRow: View {
    let env: BootEnvironment
    let isActivating: Bool
    let onActivate: () -> Void
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: env.active ? "star.fill" : "star")
                .foregroundStyle(env.active ? .yellow : .secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(env.name).font(.body.weight(.medium))
                    if env.active {
                        Text("Active").font(.caption2.bold())
                            .foregroundStyle(.green)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.green.opacity(0.12), in: Capsule())
                    }
                    if env.keepForever {
                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.orange)
                    }
                }
                HStack(spacing: 10) {
                    InlineLabel(env.formattedDate, systemImage: "calendar")
                        .font(.caption).foregroundStyle(.secondary)
                    InlineLabel(env.formattedSize, systemImage: "internaldrive")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !env.active {
                if isActivating {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Activate") { onActivate() }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .padding(.vertical, isCompactMode ? 0 : 4)
    }
}

// MARK: - User Row
private struct UserRow: View {
    let user: TrueNASUser
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(user.builtIn ? Color.blue.opacity(0.15) : Color.purple.opacity(0.15))
                    .frame(width: 32, height: 32)
                Text(String(user.username.prefix(1)).uppercased())
                    .font(.subheadline.bold())
                    .foregroundStyle(user.builtIn ? .blue : .purple)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(user.username).font(.body.weight(.medium))
                    if user.locked {
                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.orange)
                    }
                    if user.sudoEnabled {
                        Text("sudo").font(.caption2.bold()).foregroundStyle(.red)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color.red.opacity(0.12), in: Capsule())
                    }
                }
                Text(user.fullName.isEmpty ? user.shell : user.fullName)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(verbatim: "UID \(user.id)").font(.caption2.monospaced()).foregroundStyle(.secondary).fixedSize()
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
    }
}

// MARK: - Group Row
private struct GroupRow: View {
    let group: TrueNASGroup
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.3.fill").foregroundStyle(.teal).frame(minWidth: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(group.name).font(.body.weight(.medium))
                    if group.sudoEnabled {
                        Text("sudo").font(.caption2.bold()).foregroundStyle(.red)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color.red.opacity(0.12), in: Capsule())
                    }
                }
                Text("\(group.users.count) member\(group.users.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(verbatim: "GID \(group.id)").font(.caption2.monospaced()).foregroundStyle(.secondary).fixedSize()
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
    }
}

// MARK: - Certificate Row
private struct CertRow: View {
    let cert: Certificate
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield.fill").foregroundStyle(cert.expiryColor).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(cert.name).font(.body.weight(.medium))
                Text(cert.commonName).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Text(cert.keyType + " \(cert.keyLength)-bit")
                        .font(.caption2).foregroundStyle(.secondary)
                    if !cert.issuer.isEmpty && cert.issuer != "—" {
                        Text(cert.issuer).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(cert.expiryLabel)
                    .font(.caption.bold())
                    .foregroundStyle(cert.expiryColor)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(cert.expiryColor.opacity(0.1), in: Capsule())
                if let until = cert.until {
                    Text(until, format: .dateTime.month(.abbreviated).day().year())
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
    }
}

// MARK: - Audit Row
private struct AuditRow: View {
    let entry: AuditEntry
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: entry.statusIcon)
                .foregroundStyle(entry.statusColor)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.event).font(.subheadline.weight(.medium))
                    Text(entry.service).font(.caption2.bold())
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                HStack(spacing: 8) {
                    Text(entry.username).font(.caption).foregroundStyle(.secondary)
                    // Only apply monospace for real IP addresses, not placeholder "—"
                    if entry.address == "—" {
                        Text(entry.address).font(.caption).foregroundStyle(.tertiary)
                    } else {
                        Text(entry.address).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            Text(entry.relativeTime).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
    }
}

// MARK: - Searchable Audit Log View
private struct AuditLogView: View {
    let entries: [AuditEntry]
    let failures: LoadFailures
    let onRefresh: () async -> Void
    @State private var searchText = ""
    @State private var filterService = "All"
    @Environment(\.isCompactMode) private var isCompactMode

    init(entries: [AuditEntry], failures: LoadFailures, _ onRefresh: @escaping () async -> Void) {
        self.entries   = entries
        self.failures  = failures
        self.onRefresh = onRefresh
    }

    private var services: [String] {
        ["All"] + Array(Set(entries.map(\.service))).sorted()
    }

    private var filtered: [AuditEntry] {
        entries.filter { entry in
            let matchesSearch = matches(searchText, in: [entry.username, entry.event, entry.address])
            let matchesService = filterService == "All" || entry.service == filterService
            return matchesSearch && matchesService
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ListSearchBar(text: $searchText, prompt: "Search the audit log")
            // Service filter chips — above the list, no Section wrapper
            if services.count > 2 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(services, id: \.self) { svc in
                            Button {
                                filterService = svc
                            } label: {
                                Text(svc)
                                    .font(.caption.weight(filterService == svc ? .semibold : .regular))
                                    .foregroundStyle(filterService == svc ? .white : .primary)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(filterService == svc ? Color.accentColor : Color.secondary.opacity(0.15),
                                                in: Capsule())
                            }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
                Divider()
            }

            ListState(isEmpty: entries.isEmpty, failures: failures, sections: ["the audit log"],
                      empty: EmptyText("No Events", icon: "doc.text.magnifyingglass",
                                       detail: "Nothing has been recorded in the audit log."),
                      refresh: onRefresh) {
                List {
                    Section(filtered.count == entries.count
                            ? "\(filtered.count) events"
                            : "\(filtered.count) of \(entries.count) events") {
                        if filtered.isEmpty {
                            ContentUnavailableView.search(text: searchText)
                        } else {
                            ForEach(filtered) { entry in
                                AuditRow(entry: entry)
                                    .compactListRow(isCompactMode)
                            }
                        }
                    }
                }
            }
        }
    }
}

#Preview {
    SystemView()
        .environment(SystemViewModel())
        .environment(DashboardViewModel())
        .environment(SettingsViewModel())
}
