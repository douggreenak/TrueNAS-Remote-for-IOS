import SwiftUI
import Charts   // Used only by InterfaceDetailView — not in any scrolling list rows

struct NetworkView: View {
    @Environment(NetworkViewModel.self)  private var vm
    @Environment(SettingsViewModel.self) private var settings
    @Environment(\.isCompactMode)        private var isCompactMode
    @State private var segment       = 0   // 0=Interfaces 1=Config 2=Routes
    @State private var builtSegments : Set<Int> = [0]

    private let tabs: [(label: String, icon: String)] = [
        ("Interfaces", "network"),
        ("Config",     "slider.horizontal.3"),
        ("Routes",     "arrow.triangle.swap"),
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
            .pageLoading(vm.isLoading && vm.interfaces.isEmpty)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    tabBar
                    Divider()
                }
            }
            .navigationTitle("Network")
            .loadFailures(vm.failures)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if vm.isLoading { ProgressView().controlSize(.small) }
                }
            }
            .task {
                await vm.refresh()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    await vm.refresh(force: true)
                }
            }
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
        }
    }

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

    // MARK: - Interfaces
    private var interfacesList: some View {
        Group {
            if vm.isLoading && vm.interfaces.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.interfaces.isEmpty {
                ContentUnavailableView("No Interfaces",
                    systemImage: "network.slash",
                    description: Text("No network interfaces found."))
            } else {
                List(vm.interfaces) { iface in
                    NavigationLink(destination: InterfaceDetailView(interface: iface)) {
                        InterfaceRow(interface: iface)
                    }
                    .compactListRow(isCompactMode)
                }
                .listStyle(.insetGrouped)
                .refreshable { await vm.refresh(force: true) }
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
        Group {
            if vm.isLoading && vm.staticRoutes.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.staticRoutes.isEmpty {
                ContentUnavailableView("No Static Routes",
                    systemImage: "arrow.triangle.branch",
                    description: Text("No static routes configured."))
            } else {
                List(vm.staticRoutes) { route in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(route.destination).font(.body.monospaced())
                            Spacer()
                            Text("via \(route.gateway)").font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        if !route.description.isEmpty {
                            Text(route.description).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.insetGrouped)
            }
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
                HStack(spacing: 6) {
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
                    HStack(spacing: 10) {
                        if interface.hasRateSample {
                            Label(formatBps(interface.inBytesPerSec), systemImage: "arrow.down")
                                .font(.caption2).foregroundStyle(.blue)
                            Label(formatBps(interface.outBytesPerSec), systemImage: "arrow.up")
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

    private func formatBps(_ bps: Double) -> String {
        let mbps = bps / 1_000_000
        if mbps >= 1000 { return String(format: "%.1f Gbps", mbps / 1000) }
        if mbps >= 1 { return String(format: "%.1f Mbps", mbps) }
        return String(format: "%.0f Kbps", bps / 1000)
    }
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
    @State private var netChartSelection: Date? = nil

    var body: some View {
        List {
            Section("Status") {
                HStack {
                    Text("Link State")
                    Spacer()
                    Label(interface.linkState ? "Up" : "Down",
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
                        LabeledContent("Current In",  value: formatBps(interface.inBytesPerSec))
                        LabeledContent("Current Out", value: formatBps(interface.outBytesPerSec))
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
                                        ("In",  String(format: "%.1f MB/s", Double(nearest.inBytes) / 1e6),  .blue),
                                        ("Out", String(format: "%.1f MB/s", Double(nearest.outBytes) / 1e6), .orange),
                                    ])
                                }
                        }
                        ForEach(interface.trafficHistory) { sample in
                            LineMark(x: .value("Time", sample.time),
                                     y: .value("In MB/s", sample.inBytes / 1_000_000))
                                .foregroundStyle(.blue)
                                .interpolationMethod(.catmullRom)
                            LineMark(x: .value("Time", sample.time),
                                     y: .value("Out MB/s", sample.outBytes / 1_000_000))
                                .foregroundStyle(.orange)
                                .interpolationMethod(.catmullRom)
                        }
                    }
                    .chartXAxis(.hidden)
                    .chartXSelection(value: $netChartSelection)
                    .frame(height: 120)
                    HStack(spacing: 16) {
                        Label("In", systemImage: "circle.fill").foregroundStyle(.blue).font(.caption)
                        Label("Out", systemImage: "circle.fill").foregroundStyle(.orange).font(.caption)
                    }
                }
            }
        }
        .navigationTitle(interface.name)
        .toolbarTitleDisplayMode(.inline)
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
    }

    private func formatBytes(_ b: Int64) -> String {
        let gb = Double(b) / 1e9
        let mb = Double(b) / 1e6
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        return String(format: "%.1f MB", mb)
    }

    private func formatBps(_ bps: Double) -> String {
        let mbps = bps / 1_000_000
        if mbps >= 1000 { return String(format: "%.1f Gbps", mbps / 1000) }
        if mbps >= 1 { return String(format: "%.1f Mbps", mbps) }
        return String(format: "%.0f Kbps", bps / 1000)
    }
}


#Preview {
    NetworkView()
        .environment(NetworkViewModel())
        .environment(SettingsViewModel())
}
