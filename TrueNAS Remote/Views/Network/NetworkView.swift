import SwiftUI
import Charts   // Used only by InterfaceDetailView — not in any scrolling list rows

struct NetworkView: View {
    let title: String
    private let offered: [Int]
    /// Which of `tabs` to offer. IPMI only where the server has it.
    private var shown: [Int] { offered.filter { $0 != 3 || vm.hasIPMI } }
    @State private var changes = InterfaceChanges()
    @State private var sheet: Sheet?
    @State private var isAddingRoute = false
    private enum Sheet: Int, Identifiable { case interface, settings; var id: Int { rawValue } }
    @Environment(NetworkViewModel.self)  private var vm
    @Environment(SettingsViewModel.self) private var settings
    @Environment(\.isCompactMode)        private var isCompactMode
    @State private var segment       = 0   // 0=Interfaces 1=Config 2=Routes
    @State private var builtSegments : Set<Int> = [0]

    private let tabs: [(label: String, icon: String)] = [
        ("Interfaces", "network"),
        ("Config",     "slider.horizontal.3"),
        ("Routes",     "arrow.triangle.swap"),
        ("IPMI",       "cpu"),
    ]

    init(title: String = "Network", shown: [Int] = Array(0..<4)) {
        self.title = title
        self.offered = shown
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
                    InterfaceChangesBanner(changes: changes)
                    Divider()
                }
            }
            .navigationTitle(title)
            .onChange(of: segment) { _, new in builtSegments.insert(new) }
            .opensRequestedTab(title: title, shown: shown, segment: $segment)
            .loadFailures(vm.failures, shownInPlace: ["interfaces"])
            .toolbarTitleDisplayMode(.inline)
            .activityButton()
            .accessNotice("interface.update")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    switch segment {
                    case 0: Button("Add Interface", systemImage: "plus") { sheet = .interface }.requires("interface.create")
                    case 1: Button("Edit Network Settings", systemImage: "pencil") { sheet = .settings }.requires("network.configuration.update")
                    case 2: Button("Add Static Route", systemImage: "plus") { isAddingRoute = true }.requires("staticroute.create")
                    default: EmptyView()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if vm.isLoading { ProgressView().controlSize(.small) }
                }
            }
            .sheet(item: $sheet, onDismiss: { Task { await reload() } }) { sheet in
                switch sheet {
                case .interface: InterfaceForm(interface: nil, done: reload)
                case .settings:  NetworkSettingsForm()
                }
            }
            .background { Color.clear.sheet(item: Binding(get: { changes.isPageOpen ? nil : changes.losses }, set: { changes.losses = $0 })) { NetworkLossesForm(losses: $0, changes: changes) } }
            .errorAlert(Binding(get: { changes.isPageOpen ? nil : changes.problem }, set: { changes.problem = $0 }))
            .task {
                await vm.refresh()
                await changes.refresh()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    await reload()
                }
            }
    }

    private func reload() async {
        await vm.refresh(force: true)
        await changes.refresh()
    }

    @ViewBuilder private var tabContent: some View {
        ZStack {
            if builtSegments.contains(0) {
                interfacesList.opacity(segment == 0 ? 1 : 0).allowsHitTesting(segment == 0)
            }
            if builtSegments.contains(1) {
                configView.opacity(segment == 1 ? 1 : 0).allowsHitTesting(segment == 1)
            }
            if builtSegments.contains(2) {
                routesList.opacity(segment == 2 ? 1 : 0).allowsHitTesting(segment == 2)
            }
            if builtSegments.contains(3) {
                IPMIView().opacity(segment == 3 ? 1 : 0).allowsHitTesting(segment == 3)
            }
        }
    }

    // MARK: - Interfaces
    private var interfacesList: some View {
        ItemList(items: vm.interfaces, failures: vm.failures, section: "interfaces",
                 empty: EmptyText("No Interfaces", icon: "network.slash", detail: "No network interfaces found."),
                 searchText: { [$0.name, $0.macAddress] + $0.ipv4Addresses + $0.ipv6Addresses },
                 sorts: [.text("Name") { $0.name },
                         SortOption(name: "Connected First") { $0.linkState && !$1.linkState }],
                 refresh: { await vm.refresh(force: true) }) { iface in
            NavigationLink(destination: InterfaceDetailView(interface: iface, changes: changes, reload: reload)) {
                InterfaceRow(interface: iface)
            }
        }
    }

    // MARK: - Global Config
    private var configView: some View {
        List {
            // Server addresses: IP + hostname/domain from live interface data
            let activeIfaces = vm.interfaces.filter { $0.linkState && !$0.ipv4Addresses.isEmpty }
            if !activeIfaces.isEmpty {
                Section("Server Addresses") {
                    ForEach(activeIfaces) { iface in
                        ForEach(iface.ipv4Addresses, id: \.self) { ip in
                            let fqdn = vm.networkConfig.domain.isEmpty
                                ? vm.networkConfig.hostname
                                : "\(vm.networkConfig.hostname).\(vm.networkConfig.domain)"
                            HStack(spacing: 10) {
                                Image(systemName: "server.rack")
                                    .foregroundStyle(.blue)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ip)
                                        .font(.body.monospaced())
                                        .textSelection(.enabled)
                                    Text(fqdn)
                                        .font(.caption).foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                                Spacer()
                                Text(iface.name)
                                    .font(.caption2).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }

            Section("Hostname") {
                LabeledContent("Hostname", value: vm.networkConfig.hostname)
                if vm.networkConfig.domain != "—" && !vm.networkConfig.domain.isEmpty {
                    LabeledContent("Domain", value: vm.networkConfig.domain)
                }
                if vm.networkConfig.outboundInterface != "—" && !vm.networkConfig.outboundInterface.isEmpty {
                    LabeledContent("Outbound Interface", value: vm.networkConfig.outboundInterface)
                }
            }
            Section("Gateways") {
                if vm.networkConfig.ipv4Gateway != "—" && !vm.networkConfig.ipv4Gateway.isEmpty {
                    LabeledContent("IPv4 Gateway", value: vm.networkConfig.ipv4Gateway)
                        .textSelection(.enabled)
                } else {
                    LabeledContent("IPv4 Gateway", value: "Not configured")
                }
                if vm.networkConfig.ipv6Gateway != "—" && !vm.networkConfig.ipv6Gateway.isEmpty {
                    LabeledContent("IPv6 Gateway", value: vm.networkConfig.ipv6Gateway)
                        .textSelection(.enabled)
                } else {
                    LabeledContent("IPv6 Gateway", value: "Not configured")
                }
            }
            Section("DNS") {
                if vm.networkConfig.nameservers.isEmpty {
                    Text("No nameservers configured").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(vm.networkConfig.nameservers, id: \.self) { ns in
                        LabeledContent("Nameserver", value: ns)
                            .font(.body.monospaced())
                            .textSelection(.enabled)
                    }
                }
            }
            if !vm.networkConfig.httpProxy.isEmpty {
                Section("Proxy") {
                    LabeledContent("HTTP Proxy", value: vm.networkConfig.httpProxy)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - Static Routes
    private var routesList: some View {
        ObjectPage(type: .staticRoute, changed: reload, isAdding: $isAddingRoute) { StaticRouteFields(draft: $0, errors: $1) }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                NavigationLink { SystemRoutesView() } label: { Label("Routes in Use", systemImage: "arrow.triangle.swap").frame(maxWidth: .infinity).padding(12) }
                    .background(.bar)
            }
    }
}

// MARK: - Interface Row
struct InterfaceRow: View {
    let interface: NetworkInterface
    @Environment(\.isCompactMode) private var isCompactMode

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(interface.linkState ? Color.green.opacity(0.15) : Color.red.opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: typeIcon)
                    .foregroundStyle(interface.linkState ? .green : .red)
                    .font(.system(size: 16))
            }

            VStack(alignment: .leading, spacing: 4) {
                WrappingRow {
                    Text(interface.name).font(.body.weight(.medium))
                    Text(interface.type.label)
                        .font(.caption2.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                    if interface.linkState {
                        if let speed = interface.speed {
                            Text("\(speed) Mbps")
                                .font(.caption2)
                                .foregroundStyle(.green)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Color.green.opacity(0.1), in: Capsule())
                        }
                    } else {
                        Text("Down").font(.caption2.bold()).foregroundStyle(.red)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.red.opacity(0.1), in: Capsule())
                    }
                }
                if let ip = interface.ipv4Addresses.first {
                    Text(ip).font(.caption.monospaced()).foregroundStyle(.secondary)
                } else if !interface.linkState {
                    Text("No link").font(.caption).foregroundStyle(.tertiary)
                }
                if interface.linkState && interface.hasCounters {
                    WrappingRow(spacing: 10) {
                        if interface.hasRateSample {
                            InlineLabel(NetworkInterface.rate(interface.inBytesPerSec), systemImage: "arrow.down")
                                .font(.caption2).foregroundStyle(.blue)
                            InlineLabel(NetworkInterface.rate(interface.outBytesPerSec), systemImage: "arrow.up")
                                .font(.caption2).foregroundStyle(.orange)
                        } else {
                            ProgressView().controlSize(.mini)
                            Text("Calculating…").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Spacer()

            // Mini sparkline for active interfaces
            if interface.linkState && interface.trafficHistory.count > 2 {
                NetSparkline(samples: interface.trafficHistory)
                    .frame(width: 60, height: 28)
            }
        }
        .padding(.vertical, isCompactMode ? 0 : 4)
    }

    private var typeIcon: String { interface.type.icon }

}

// MARK: - Net Sparkline
/// Canvas-based sparkline — avoids the Swift Charts layout/rendering pipeline
/// inside a scrolling list. Direct Core Graphics drawing is orders of magnitude
/// cheaper per row than Chart { LineMark + AreaMark }.
private struct NetSparkline: View {
    let samples: [TrafficSample]

    var body: some View {
        Canvas { ctx, size in
            guard samples.count > 1 else { return }
            let values = samples.map { $0.inBytes }
            let maxV = values.max().map { max($0, 1) } ?? 1
            let w = size.width / CGFloat(samples.count - 1)
            let h = size.height

            // Area fill (gradient via two passes would be expensive — use flat tint instead)
            var areaPath = Path()
            areaPath.move(to: CGPoint(x: 0, y: h))
            for (i, v) in values.enumerated() {
                let x = CGFloat(i) * w
                let y = h - h * CGFloat(v) / CGFloat(maxV)
                areaPath.addLine(to: CGPoint(x: x, y: y))
            }
            areaPath.addLine(to: CGPoint(x: CGFloat(samples.count - 1) * w, y: h))
            areaPath.closeSubpath()
            ctx.fill(areaPath, with: .color(.blue.opacity(0.18)))

            // Line
            var linePath = Path()
            for (i, v) in values.enumerated() {
                let pt = CGPoint(x: CGFloat(i) * w,
                                 y: h - h * CGFloat(v) / CGFloat(maxV))
                if i == 0 { linePath.move(to: pt) } else { linePath.addLine(to: pt) }
            }
            ctx.stroke(linePath, with: .color(.blue), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
    }
}

// MARK: - Interface Detail
struct InterfaceDetailView: View {
    let interface: NetworkInterface
    let changes: InterfaceChanges
    let reload: () async -> Void
    @State private var editing: Edited?
    @State private var pending: PendingAction?
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss
    private struct Edited: Identifiable { let id = UUID(); let interface: Draft }
    @State private var netChartSelection: Date? = nil

    var body: some View {
        List {
            Section("Status") {
                HStack {
                    Text("Link State")
                    Spacer()
                    InlineLabel(interface.linkState ? "Up" : "Down",
                          systemImage: interface.linkState ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(interface.linkState ? .green : .red)
                        .font(.caption.bold())
                }
                LabeledContent("Type", value: interface.type.label)
                if let speed = interface.speed {
                    LabeledContent("Speed", value: "\(speed) Mbps")
                }
                LabeledContent("MTU", value: "\(interface.mtu)")
                LabeledContent("MAC", value: interface.macAddress)
            }

            Section("Addresses") {
                if interface.ipv4Addresses.isEmpty && interface.ipv6Addresses.isEmpty {
                    Text("No addresses assigned").foregroundStyle(.secondary)
                }
                ForEach(interface.ipv4Addresses, id: \.self) { ip in
                    LabeledContent("IPv4", value: ip)
                }
                ForEach(interface.ipv6Addresses, id: \.self) { ip in
                    LabeledContent("IPv6", value: ip)
                }
                LabeledContent("DHCP", value: interface.dhcp ? "Yes" : "No")
            }

            if interface.hasCounters {
                Section("Traffic") {
                    LabeledContent("Total Received", value: formatBytes(interface.inBytes))
                    LabeledContent("Total Sent",     value: formatBytes(interface.outBytes))
                    if interface.hasRateSample {
                        LabeledContent("Current In",  value: NetworkInterface.rate(interface.inBytesPerSec))
                        LabeledContent("Current Out", value: NetworkInterface.rate(interface.outBytesPerSec))
                    } else {
                        LabeledContent("Current In")  { ProgressView().controlSize(.small) }
                        LabeledContent("Current Out") { ProgressView().controlSize(.small) }
                    }
                }
            }

            if interface.trafficHistory.count > 1 {
                Section("Traffic History") {
                    Chart {
                        if let date = netChartSelection,
                           let nearest = interface.trafficHistory.min(by: {
                               abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date))
                           }) {
                            RuleMark(x: .value("Selected", nearest.time))
                                .foregroundStyle(.secondary.opacity(0.4))
                                .lineStyle(StrokeStyle(lineWidth: 1))
                                .annotation(position: .top, alignment: .leading, spacing: 4,
                                            overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                                    ChartPointTooltip(time: nearest.time, entries: [
                                        ("In",  NetworkInterface.rate(nearest.inBytes),  .blue),
                                        ("Out", NetworkInterface.rate(nearest.outBytes), .orange),
                                    ])
                                }
                        }
                        ForEach(interface.trafficHistory) { sample in
                            LineMark(x: .value("Time", sample.time),
                                     y: .value("In Mb/s", sample.inBytes * 8 / 1_000_000))
                                .foregroundStyle(.blue)
                                .interpolationMethod(.catmullRom)
                            LineMark(x: .value("Time", sample.time),
                                     y: .value("Out Mb/s", sample.outBytes * 8 / 1_000_000))
                                .foregroundStyle(.orange)
                                .interpolationMethod(.catmullRom)
                        }
                    }
                    .chartXAxis(.hidden)
                    .chartXSelection(value: $netChartSelection)
                    .frame(height: 120)
                    HStack(spacing: 16) {
                        InlineLabel("In", systemImage: "circle.fill").foregroundStyle(.blue).font(.caption)
                        InlineLabel("Out", systemImage: "circle.fill").foregroundStyle(.orange).font(.caption)
                    }
                }
            }
        }
        .navigationTitle(interface.name)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Interface Actions", systemImage: "ellipsis") {
                    Button("Edit", systemImage: "pencil") { edit() }
                    Button(interface.type == .physical ? "Reset Settings" : "Delete", systemImage: "trash", role: .destructive) { confirmDeletion() }
                }
                .requires("interface.update")
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { InterfaceChangesBanner(changes: changes) }
        .confirmation($pending)
        .sheet(item: $editing) { InterfaceForm(interface: $0.interface, done: reload) }
        .errorAlert($problem)
        .onAppear { changes.isPageOpen = true }
        .onDisappear { changes.isPageOpen = false }
        .background { Color.clear.errorAlert(Bindable(changes).problem) }
        .background { Color.clear.sheet(item: Bindable(changes).losses) { NetworkLossesForm(losses: $0, changes: changes) } }
        .task {
            // The page underneath stops refreshing while this one is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await changes.refresh()
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
    }

    private func edit() {
        Task {
            do {
                let params = try JSONSerialization.data(withJSONObject: [[["id", "=", interface.id]]])
                let found = try await TrueNASNetworkManager.shared.call(method: "interface.query", params: params, as: [Draft].self)
                guard let current = found.first(where: { $0.text("id") == interface.id }) else { problem = "The server no longer has \(interface.name)."; return }
                editing = Edited(interface: current)
            } catch { problem = error.localizedDescription }
        }
    }

    private func confirmDeletion() {
        let isPhysical = interface.type == .physical
        pending = PendingAction(title: isPhysical ? "Reset \(interface.name)" : "Delete \(interface.name)", target: interface.name,
                                effects: [isPhysical ? "Its addresses and other settings are removed." : "The interface and its addresses are removed.",
                                          "Nothing changes until you test it, and the test is undone after a minute unless you keep it."], button: isPhysical ? "Reset" : "Delete") {
            Task {
                do {
                    try await TrueNASNetworkManager.shared.send("interface.delete", [interface.id])
                    await reload()
                    dismiss()
                } catch { problem = error.localizedDescription }
            }
        }
    }

    private func formatBytes(_ b: Int64) -> String {
        let gb = Double(b) / 1e9
        let mb = Double(b) / 1e6
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        return String(format: "%.1f MB", mb)
    }

}


#Preview {
    NetworkView()
        .environment(NetworkViewModel())
        .environment(SettingsViewModel())
}
