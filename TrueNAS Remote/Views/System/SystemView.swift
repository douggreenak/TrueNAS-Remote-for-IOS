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
    @State private var creatingCertificate: CertificateKind?
    @State private var isConfiguringAudit = false
    @State private var auditExport: String?
    private enum AccountPage { case privileges, keys }
    @Environment(SystemViewModel.self)     private var vm
    @Environment(DashboardViewModel.self)  private var dashboard
    @Environment(SettingsViewModel.self)   private var settings
    @Environment(\.isCompactMode)          private var isCompactMode
    @State private var segment       = 0  // 0=Alerts 1=Boot 2=Users 3=Certs 4=Audit 5=Update 6=Directory 7=SSH 8=Cloud 9=Settings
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
        ("Settings",  "gearshape.fill"),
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
            .loadFailures(vm.failures, shownInPlace: ["alerts", "boot environments"])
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
                    if segment == 3 {
                        Menu("Add Certificate", systemImage: "plus") {
                            Button("Import Certificate", systemImage: "square.and.arrow.down") { creatingCertificate = .imported }
                            Button("New Signing Request", systemImage: "signature") { creatingCertificate = .request }
                            Button("Import Signing Request", systemImage: "tray.and.arrow.down") { creatingCertificate = .importedRequest }
                        }
                        .requires("certificate.create")
                    }
                    if segment == 4 {
                        Menu("Audit Log Actions", systemImage: "ellipsis") {
                            ForEach(["CSV", "JSON", "YAML"], id: \.self) { format in
                                Button("Save as \(format)", systemImage: "square.and.arrow.down") { auditExport = format }
                            }
                            Divider()
                            Button("Settings", systemImage: "gearshape") { isConfiguringAudit = true }.requires("audit.update")
                        }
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
                BootEnvironmentsView().opacity(segment == 1 ? 1 : 0).allowsHitTesting(segment == 1)
            }
            if builtSegments.contains(2) {
                usersView.opacity(segment == 2 ? 1 : 0).allowsHitTesting(segment == 2)
            }
            if builtSegments.contains(3) {
                CertificatesView(creating: $creatingCertificate).opacity(segment == 3 ? 1 : 0).allowsHitTesting(segment == 3)
            }
            if builtSegments.contains(4) {
                AuditLogView(isConfiguring: $isConfiguringAudit, exportFormat: $auditExport).opacity(segment == 4 ? 1 : 0).allowsHitTesting(segment == 4)
            }
            if builtSegments.contains(5) {
                UpdatePage().opacity(segment == 5 ? 1 : 0).allowsHitTesting(segment == 5)
            }
            if builtSegments.contains(6) {
                DirectoryServicesView(lockout: lockout).opacity(segment == 6 ? 1 : 0).allowsHitTesting(segment == 6)
            }
            if builtSegments.contains(7) {
                SSHView().opacity(segment == 7 ? 1 : 0).allowsHitTesting(segment == 7)
            }
            if builtSegments.contains(9) {
                SystemSettingsView().opacity(segment == 9 ? 1 : 0).allowsHitTesting(segment == 9)
            }
            if builtSegments.contains(8) {
                ObjectPage(type: .cloudCredential, isAdding: $isAddingCloud) { CloudCredentialFields(draft: $0, errors: $1) }
                    .opacity(segment == 8 ? 1 : 0).allowsHitTesting(segment == 8)
            }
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

#Preview {
    SystemView()
        .environment(SystemViewModel())
        .environment(DashboardViewModel())
        .environment(SettingsViewModel())
}
