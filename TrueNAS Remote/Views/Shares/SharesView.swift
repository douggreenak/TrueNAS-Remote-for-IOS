import SwiftUI

struct SharesView: View {
    let title: String
    private let allShown: [Int]
    /// Which of `tabs` to offer. WebShare and S3 came with TrueNAS 27.
    private var shown: [Int] { AccountAccess.shared.isAtLeast(27) ? allShown : allShown.filter { $0 < 4 } }
    @State private var pending: PendingAction?
    @State private var isAdding = false
    @State private var openedShare: Int?
    @State private var iscsiSheet: ISCSISheet?
    @State private var iscsiPage: ISCSIPage?
    @State private var nvmeSheet: NVMeSheet?
    @State private var nvmePage: NVMePage?
    @State private var addsObject = false
    @State private var showsKeys = false
    @State private var findsFiles = false

    private enum ISCSISheet: Int, Identifiable { case setup, target, extent, settings; var id: Int { rawValue } }
    private enum NVMeSheet: Int, Identifiable { case subsystem, settings; var id: Int { rawValue } }
    private enum NVMePage { case ports, hosts, sessions }
    private enum ISCSIPage { case portals, initiators, auths, sessions }
    @State private var isConfiguring = false
    @State private var showsSessions = false
    @Environment(SharesViewModel.self)   private var vm
    @Environment(SettingsViewModel.self) private var settings
    @Environment(\.isCompactMode)        private var isCompactMode
    @State private var segment       = 0   // 0=SMB 1=NFS 2=iSCSI 3=NVMe-oF 4=WebShare 5=S3
    @State private var builtSegments : Set<Int> = [0]

    private let tabs: [(label: String, icon: String)] = [
        ("SMB",   "pc"),
        ("NFS",   "server.rack"),
        ("iSCSI", "externaldrive.connected.to.line.below.fill"),
        ("NVMe-oF", "memorychip"),
        ("WebShare", "globe"),
        ("S3", "archivebox"),
    ]

    init(title: String = "Shares", shown: [Int] = Array(0..<6)) {
        self.title = title
        allShown = shown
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
            .loadFailures(vm.failures, shownInPlace: ["SMB shares", "NFS exports"])
            .accessNotice("sharing.smb.update")
            .confirmation($pending)
            .toolbarTitleDisplayMode(.inline)
            .activityButton()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if vm.isLoading { ProgressView().controlSize(.small) }
                }
                ToolbarItem(placement: .primaryAction) {
                    if segment == 5 {
                        Menu("Manage S3", systemImage: "ellipsis") {
                            Button("Add Bucket", systemImage: "plus") { addsObject = true }.requires("sharing.s3.create")
                            Button("Access Keys", systemImage: "key") { showsKeys = true }
                            Button("S3 Settings", systemImage: "gearshape") { isConfiguring = true }.requires("s3.update")
                        }
                    }
                    if segment == 4 {
                        Menu("Manage WebShare", systemImage: "ellipsis") {
                            Button("Add WebShare", systemImage: "plus") { addsObject = true }.requires("sharing.webshare.create")
                            Button("Find Files", systemImage: "magnifyingglass") { findsFiles = true }.requires("truesearch.query")
                            Button("WebShare Settings", systemImage: "gearshape") { isConfiguring = true }.requires("webshare.update")
                        }
                    }
                    if segment == 3 {
                        Menu("Manage NVMe-oF", systemImage: "ellipsis") {
                            Button("Add Subsystem", systemImage: "plus") { nvmeSheet = .subsystem }.requires("nvmet.subsys.create")
                            Divider()
                            Button("Ports", systemImage: "network") { nvmePage = .ports }
                            Button("Hosts", systemImage: "desktopcomputer") { nvmePage = .hosts }
                            Button("Sessions", systemImage: "person.2") { nvmePage = .sessions }
                            Button("NVMe-oF Settings", systemImage: "gearshape") { nvmeSheet = .settings }.requires("nvmet.global.update")
                        }
                    }
                    if segment == 2 {
                        Menu("Manage iSCSI", systemImage: "ellipsis") {
                            Button("Guided Setup", systemImage: "wand.and.stars") { iscsiSheet = .setup }.requires("iscsi.target.create")
                            Button("Add Target", systemImage: "plus") { iscsiSheet = .target }.requires("iscsi.target.create")
                            Button("Add Extent", systemImage: "plus") { iscsiSheet = .extent }.requires("iscsi.extent.create")
                            Divider()
                            Button("Portals", systemImage: "network") { iscsiPage = .portals }
                            Button("Initiator Groups", systemImage: "desktopcomputer") { iscsiPage = .initiators }
                            Button("CHAP Accounts", systemImage: "key") { iscsiPage = .auths }
                            Button("Sessions", systemImage: "person.2") { iscsiPage = .sessions }
                            Button("iSCSI Settings", systemImage: "gearshape") { iscsiSheet = .settings }.requires("iscsi.global.update")
                        }
                    }
                    if segment == 1 {
                        Menu("Manage NFS", systemImage: "ellipsis") {
                            Button("Add Export", systemImage: "plus") { isAdding = true }.requires("sharing.nfs.create")
                            Button("Connected Clients", systemImage: "desktopcomputer") { showsSessions = true }.requires("nfs.get_nfs3_clients")
                            Button("NFS Settings", systemImage: "gearshape") { isConfiguring = true }.requires("nfs.update")
                        }
                    }
                    if segment == 0 {
                        Menu("Manage SMB", systemImage: "ellipsis") {
                            Button("Add Share", systemImage: "plus") { isAdding = true }.requires("sharing.smb.create")
                            Button("Connected People", systemImage: "person.2") { showsSessions = true }
                            Button("SMB Settings", systemImage: "gearshape") { isConfiguring = true }.requires("smb.update")
                        }
                    }
                }
            }
            .task { await vm.refresh() }
            .sheet(isPresented: $isAdding) { if segment == 0 { SMBShareForm(share: nil, vm: vm) } else { NFSShareForm(share: nil, vm: vm) } }
            .sheet(isPresented: $isConfiguring) {
                switch segment { case 0: SMBServiceForm(); case 4: WebShareServiceForm(); case 5: S3ServiceForm(); default: NFSServiceForm() }
            }
            .navigationDestination(isPresented: $showsKeys) { ObjectPage(type: .s3Key) { S3KeyFields(draft: $0, errors: $1) } }
            .navigationDestination(isPresented: $findsFiles) { FileSearchView() }
            .sheet(item: $iscsiSheet) { sheet in
                let refresh: () async -> Void = { await vm.refresh(force: true) }
                switch sheet {
                case .setup:    ISCSISetupForm(vm: vm)
                case .target:   ObjectForm(type: .iscsiTarget, object: nil, saved: refresh) { ISCSITargetFields(draft: $0, errors: $1, vm: vm) }
                case .extent:   ObjectForm(type: .iscsiExtent, object: nil, saved: refresh) { ISCSIExtentFields(draft: $0, errors: $1) }
                case .settings: ISCSIServiceForm()
                }
            }
            .sheet(item: $nvmeSheet) { sheet in
                switch sheet {
                case .subsystem: ObjectForm(type: .nvmeSubsystem, object: nil, saved: { await vm.refresh(force: true) }) { NVMeSubsystemFields(draft: $0, errors: $1) }
                case .settings:  NVMeServiceForm()
                }
            }
            .navigationDestination(item: $nvmePage) { page in
                let refresh: () async -> Void = { await vm.refresh(force: true) }
                switch page {
                case .ports:    ObjectPage(type: .nvmePort, changed: refresh) { NVMePortFields(draft: $0, errors: $1) }
                case .hosts:    ObjectPage(type: .nvmeHost, changed: refresh) { NVMeHostFields(draft: $0, errors: $1) }
                case .sessions: NVMeSessionsView(subsystems: vm.nvmeSubsystems)
                }
            }
            .navigationDestination(item: $iscsiPage) { page in
                let refresh: () async -> Void = { await vm.refresh(force: true) }
                switch page {
                case .portals:    ObjectPage(type: .iscsiPortal, changed: refresh) { ISCSIPortalFields(draft: $0, errors: $1) }
                case .initiators: ObjectPage(type: .iscsiInitiator, changed: refresh) { ISCSIInitiatorFields(draft: $0, errors: $1) }
                case .auths:      ObjectPage(type: .iscsiAuth, changed: refresh) { ISCSIAuthFields(draft: $0, errors: $1) }
                case .sessions:   ISCSISessionsView()
                }
            }
            .navigationDestination(item: $openedShare) { SMBShareDetailView(id: $0) }
            .navigationDestination(isPresented: $showsSessions) { if segment == 0 { SMBSessionsView() } else { NFSClientsView() } }
            .errorAlert(Bindable(vm).errorMessage)
    }

    @ViewBuilder private var tabContent: some View {
        ZStack {
            if builtSegments.contains(0) {
                smbList.opacity(segment == 0 ? 1 : 0).allowsHitTesting(segment == 0)
            }
            if builtSegments.contains(1) {
                nfsList.opacity(segment == 1 ? 1 : 0).allowsHitTesting(segment == 1)
            }
            if builtSegments.contains(2) {
                iscsiList.opacity(segment == 2 ? 1 : 0).allowsHitTesting(segment == 2)
            }
            if builtSegments.contains(3) {
                nvmeList.opacity(segment == 3 ? 1 : 0).allowsHitTesting(segment == 3)
            }
            if builtSegments.contains(4) {
                ObjectPage(type: .webShare, isAdding: adding(4)) { WebShareFields(draft: $0, errors: $1) }
                    .opacity(segment == 4 ? 1 : 0).allowsHitTesting(segment == 4)
            }
            if builtSegments.contains(5) {
                ObjectPage(type: .s3Bucket, isAdding: adding(5)) { S3BucketFields(draft: $0, errors: $1) }
                    .opacity(segment == 5 ? 1 : 0).allowsHitTesting(segment == 5)
            }
        }
    }

    private func adding(_ tab: Int) -> Binding<Bool> {
        Binding(get: { addsObject && segment == tab }, set: { addsObject = $0 })
    }

    // MARK: - SMB
    private var smbList: some View {
        ItemList(items: vm.smbShares, failures: vm.failures, section: "SMB shares",
                 empty: EmptyText("No SMB Shares", icon: "folder.fill.badge.person.crop", detail: "No Windows shares configured."),
                 searchText: { [$0.name, $0.path, $0.comment] },
                 sorts: [.text("Name") { $0.name },
                         .text("Path") { $0.path }],
                 refresh: { await vm.refresh(force: true) }) { share in
            SMBShareRow(share: share,
                        isToggling: vm.togglingShareIDs.contains(share.id),
                        onOpen: { openedShare = share.id }) {
                Haptics.impact(.light)
                if share.enabled {
                    pending = PendingAction(
                        title: "Disable Share", target: share.name,
                        effects: ["\(share.path) stops being shared over SMB.",
                                  "Anyone connected to it is disconnected."],
                        button: "Disable Share") { Task { await vm.toggleSMB(share: share) } }
                } else {
                    Task { await vm.toggleSMB(share: share) }
                }
            }
        }
    }

    // MARK: - NFS
    private var nfsList: some View {
        ItemList(items: vm.nfsShares, failures: vm.failures, section: "NFS exports",
                 empty: EmptyText("No NFS Exports", icon: "folder.fill.badge.gearshape", detail: "No NFS exports configured."),
                 searchText: { [$0.path, $0.comment, $0.networksDisplay] },
                 sorts: [.text("Path") { $0.path }],
                 refresh: { await vm.refresh(force: true) }) { share in
            NavigationLink { NFSShareDetailView(id: share.id) } label: { NFSShareRow(share: share) }
        }
    }

    // MARK: - NVMe-oF
    private var nvmeList: some View {
        ListState(isEmpty: vm.nvmeSubsystems.isEmpty, failures: vm.failures, sections: ["NVMe-oF subsystems"],
                  empty: EmptyText("No NVMe-oF Subsystems", icon: "memorychip", detail: "Subsystems offer zvols and files to other computers as NVMe disks."),
                  refresh: { await vm.refresh(force: true) }) {
            List(vm.nvmeSubsystems, id: \.["id"].int) { subsystem in
                let id = subsystem["id"].int ?? 0
                let disks = vm.nvmeNamespaces.filter { $0["subsys"].object?["id"]?.int == id }.count
                NavigationLink { NVMeSubsystemDetailView(id: id) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "memorychip").foregroundStyle(.blue).frame(width: 24)
                        Text(subsystem.text("name")).font(.body.weight(.medium))
                        Spacer()
                        Text("\(disks) namespace\(disks == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, isCompactMode ? 0 : 4)
                }
                .compactListRow(isCompactMode)
            }
            .tightTop()
        }
    }

    // MARK: - iSCSI
    private var iscsiList: some View {
        ListState(isEmpty: vm.iscsiTargets.isEmpty && vm.iscsiExtents.isEmpty, failures: vm.failures,
                  sections: ["iSCSI targets", "iSCSI extents"],
                  empty: EmptyText("No iSCSI Config", icon: "externaldrive.connected.to.line.below", detail: "No iSCSI targets or extents."),
                  refresh: { await vm.refresh(force: true) }) {
            List {
                if !vm.iscsiTargets.isEmpty {
                    Section("Targets") {
                        ForEach(vm.iscsiTargets) { target in
                            NavigationLink { ISCSITargetDetailView(id: target.id) } label: {
                                ISCSITargetRow(target: target, disks: vm.iscsiLinks.filter { $0["target"].int == Int64(target.id) }.count)
                            }
                            .compactListRow(isCompactMode)
                        }
                    }
                }
                if !vm.iscsiExtents.isEmpty {
                    Section("Extents") {
                        ForEach(vm.iscsiExtents) { extent in
                            NavigationLink { ISCSIExtentDetailView(id: extent.id) } label: { ISCSIExtentRow(extent: extent) }
                                .compactListRow(isCompactMode)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - SMB Share Row
private struct SMBShareRow: View {
    let share: SMBShare
    let isToggling: Bool
    let onOpen: () -> Void
    let onToggle: () -> Void
    @Environment(\.isCompactMode) private var isCompactMode

    /// The switch is outside the button: in a `NavigationLink`, tapping it would open the share.
    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) { details }.buttonStyle(.plain)
            if isToggling {
                ProgressView().controlSize(.small)
            } else {
                Toggle("Enable \(share.name)", isOn: .init(get: { share.enabled }, set: { _ in onToggle() }))
                    .labelsHidden()
                    .requires("sharing.smb.update")
            }
            Button(action: onOpen) {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
        .padding(.vertical, isCompactMode ? 0 : 4)
    }

    private var details: some View {
        HStack(spacing: 12) {
            Image(systemName: share.enabled ? "folder.fill" : "folder")
                .foregroundStyle(share.enabled ? .blue : .secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(share.name).font(.body.weight(.medium))
                Text(share.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !share.comment.isEmpty {
                    Text(share.comment)
                        .font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                }
                if share.readOnly || share.guestOk || share.browsable {
                    WrappingRow {
                        if share.readOnly  { Tag("Read-only", color: .orange) }
                        if share.guestOk   { Tag("Guest OK",  color: .yellow) }
                        if share.browsable { Tag("Browsable", color: .blue)   }
                    }
                }
            }
            Spacer(minLength: 8)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - NFS Share Row
private struct NFSShareRow: View {
    let share: NFSShare
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: share.enabled ? "folder.fill.badge.gear" : "folder.badge.gear")
                .foregroundStyle(share.enabled ? .blue : .secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(share.path).font(.body.weight(.medium)).lineLimit(1)
                if !share.comment.isEmpty {
                    Text(share.comment).font(.caption).foregroundStyle(.secondary)
                }
                Text(share.networksDisplay).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                WrappingRow(spacing: 8) {
                    if share.readOnly { Tag("Read-only", color: .orange) }
                    if !share.enabled { Tag("Disabled", color: .gray) }
                    if !share.mapallUser.isEmpty {
                        Tag("mapall:\(share.mapallUser)", color: .purple)
                    }
                }
            }
            Spacer()
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
    }
}

// MARK: - iSCSI Rows
private struct ISCSITargetRow: View {
    let target: ISCSITarget
    let disks: Int
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "externaldrive.connected.to.line.below").foregroundStyle(.blue).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(target.name).font(.body.weight(.medium))
                if !target.alias.isEmpty {
                    Text(target.alias).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text("\(disks) disk\(disks == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
    }
}

private struct ISCSIExtentRow: View {
    let extent: ISCSIExtent
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "cylinder.fill").foregroundStyle(extent.enabled ? .orange : .secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(extent.name).font(.body.weight(.medium))
                Text(extent.path.replacingOccurrences(of: "zvol/", with: "")).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if extent.size > 0 { Text(formatBytes(extent.size)).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.vertical, isCompactMode ? 0 : 2)
    }

    private func formatBytes(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .binary)
    }
}

// MARK: - Tag
private struct Tag: View {
    let text: String
    let color: Color
    init(_ text: String, color: Color) { self.text = text; self.color = color }
    var body: some View {
        Text(text)
            .font(.caption2.bold())
            .foregroundStyle(color)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }
}

#Preview {
    SharesView()
        .environment(SharesViewModel())
        .environment(SettingsViewModel())
}
