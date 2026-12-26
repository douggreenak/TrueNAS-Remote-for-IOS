import SwiftUI
import Charts

struct DashboardView: View {
    @Environment(\.temperatureUnit) private var temperatureUnit
    @Environment(DashboardViewModel.self)      private var vm
    @Environment(StorageViewModel.self)        private var storage
    @Environment(SystemViewModel.self)         private var system
    @Environment(ServicesViewModel.self)       private var services
    @Environment(SharesViewModel.self)         private var shares
    @Environment(DataProtectionViewModel.self) private var dataProtection
    @Environment(NetworkViewModel.self)        private var network
    @Environment(ReportingViewModel.self)      private var reporting
    @Environment(SettingsViewModel.self)       private var settings

    private let cols = [GridItem(.flexible(minimum: 140)), GridItem(.flexible(minimum: 140))]
    /// Manually managed so it can be cancelled when the tab goes off-screen.
    @State private var pollingTask: Task<Void, Never>?
    @State private var showServerSwitcher = false
    @State private var showCardsEditor = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                healthCard
                ForEach(settings.dashboardCards.filter { !settings.hiddenCards.contains($0) }) { card in
                    view(for: card)
                }
                Button("Edit Cards", systemImage: "slider.horizontal.3") { showCardsEditor = true }
                    .font(.subheadline)
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
            }
            .padding()
        }
        .pageLoading(vm.isLoading && vm.systemInfo.memoryTotal == 0)
        .refreshable {
            await vm.refresh()
            await storage.refreshPoolsOnly()
            await system.refreshAlerts()
            await vm.checkForUpdate(force: true)
            await vm.refreshCharts()
        }
        .navigationTitle("Dashboard")
        .loadFailures(vm.failures)
        .reload(on: "pool.query") { await storage.refreshPoolsOnly() }
        .task(id: ServerEvents.shared.connections) { await ServerEvents.shared.followLive() }
        .onChange(of: ServerEvents.shared.liveAt) {
            if let live = ServerEvents.shared.live { vm.apply(live) }
        }
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .toolbar {
            // Server switcher — always visible so users know it exists
            ToolbarItem(placement: .topBarLeading) {
                Button { showServerSwitcher = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "server.rack").font(.caption2)
                        Text(settings.activeServer?.displayName ?? "Server")
                            .font(.caption.bold())
                            .lineLimit(1)
                            .frame(maxWidth: 120, alignment: .leading)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.1), in: Capsule())
                }
            }
            ToolbarItem(placement: .primaryAction) {
                if vm.isLoading || vm.isLoadingCharts {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Refreshing data")
                }
            }
        }
        .onAppear  { startPolling() }
        .onDisappear { pollingTask?.cancel(); pollingTask = nil }
        .onChange(of: settings.serverSwitchToken) { _, _ in
            // Invalidate all per-server staleness caches then reload
            vm.resetCaches()
            storage.pools = []
            storage.invalidateCache()
            system.invalidateCache()
            services.invalidateCache()
            shares.invalidateCache()
            dataProtection.invalidateCache()
            network.invalidateCache()
            reporting.invalidateCache()
            pollingTask?.cancel()
            pollingTask = nil
            startPolling()
        }
        .sheet(isPresented: $showServerSwitcher) {
            ServerSwitcherSheet(settings: settings)
        }
        .sheet(isPresented: $showCardsEditor) {
            NavigationStack {
                DashboardCardsEditor()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showCardsEditor = false } }
                    }
            }
        }
    }

    private func startPolling() {
        guard pollingTask == nil || pollingTask?.isCancelled == true else { return }
        pollingTask = Task {
            // Fast path: system.info first, then fire chart refresh in background
            async let pools: Void = storage.refreshPoolsOnly()
            await vm.refresh()
            await pools
            await waitForChartsThenSyncToWatch()   // avoid pushing a 0%-CPU/RAM first snapshot
            Task { await vm.checkForUpdate() }
            // Polling loop — only runs while tab is visible and auto-refresh is enabled
            while !Task.isCancelled && settings.refreshInterval > 0 {
                try? await Task.sleep(for: .seconds(settings.refreshInterval))
                guard !Task.isCancelled else { return }
                await vm.refresh()
                await storage.refreshPoolsOnly()
                syncToWatch()   // push updated snapshot to Watch after each poll
            }
        }
    }

    /// Waits briefly for the first chart load so the Watch's CPU/RAM rings don't
    /// receive a misleading 0% snapshot during the fast-path/slow-path gap (same
    /// issue the ringCard loading state on this page guards against). Bounded so a
    /// slow or erroring reporting fetch can't block the Watch sync indefinitely —
    /// the Watch simply keeps showing "Open TrueNAS Remote on iPhone" until then.
    private func waitForChartsThenSyncToWatch() async {
        var waited = 0.0
        while !vm.hasLoadedChartsOnce && waited < 10 {
            try? await Task.sleep(for: .seconds(0.3))
            waited += 0.3
        }
        syncToWatch()
    }

    /// Builds a WatchPayload from current ViewModel state and sends it to the
    /// paired Apple Watch via WatchConnectivity.  No-op when Watch app is not
    /// installed or the iPhone-Watch session is inactive.
    private func syncToWatch() {
        // The widgets keep the last state that is known for certain.
        if system.failures.loaded.contains("alerts"), storage.failures.loaded.contains("pools"),
           !(system.failures.items + storage.failures.items).contains(where: { ["alerts", "pools"].contains($0.section) }) {
            BackgroundCheck.publish(server: settings.activeServer?.displayName ?? vm.systemInfo.hostname, pools: storage.pools, alerts: system.alerts)
        }
        WatchSyncManager.shared.send(payload: WatchPayload(
            hostname:   vm.systemInfo.hostname,
            cpuPercent: vm.systemInfo.cpuUsage,
            memPercent: vm.systemInfo.memoryUsedFraction * 100,
            poolsOK:    storage.pools.isEmpty || storage.pools.allSatisfy { $0.status.isHealthy },
            alertCount: system.activeAlerts.count,
            tempC:      vm.temperatures.last?.value,
            isFahrenheit: settings.temperatureUnit == .fahrenheit,
            pools:      storage.pools.map { p in
                WatchPool(name: p.name, statusOK: p.status.isHealthy,
                          usedPercent: p.usedFraction * 100)
            },
            timestamp: Date()
        ))
    }

    @ViewBuilder private func view(for card: DashboardCard) -> some View {
        switch card {
        case .alerts:      alertsCard
        case .system:      systemCard
        case .usage:       metricsGrid
        case .pools:       poolHealthSection
        case .network:     networkCard
        case .temperature: temperatureSection
        }
    }

    // MARK: - Health
    @ViewBuilder private var healthCard: some View {
        let poolsFailed = storage.failures.items.contains { $0.section == "pools" }
        let alertsFailed = system.failures.items.contains { $0.section == "alerts" }
        let isChecking = (storage.pools.isEmpty && !poolsFailed && !storage.failures.loaded.contains("pools"))
            || (system.alerts.isEmpty && !alertsFailed && !system.failures.loaded.contains("alerts"))
        let health = HealthSummary(pools: poolsFailed ? nil : storage.pools, alerts: alertsFailed ? nil : system.alerts)
        VStack(alignment: .leading, spacing: 10) {
            if isChecking {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Checking health…").font(.headline)
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: health.level.icon).foregroundStyle(health.level.color).font(.title)
                    Text(health.title).font(.headline)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("health")
                ForEach(health.issues) { issue in
                    Button {
                        switch issue.destination {
                        case .storage: Navigator.shared.open(.storage)
                        case .alerts:  Navigator.shared.showActivity(.alerts)
                        }
                    } label: { issueRow(issue.text, color: issue.level.color) }
                }
            }
            if let version = vm.availableUpdate {
                Button {
                    if let entry = SearchEntry.all.first(where: { $0.title == "Update" }) { Navigator.shared.open(entry) }
                } label: { issueRow("Update available: \(version)", color: .blue) }
            }
        }
        .buttonStyle(.plain)
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isChecking ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(health.level.color.opacity(0.12)),
                    in: RoundedRectangle(cornerRadius: 16))
    }

    private func issueRow(_ text: String, color: Color) -> some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.subheadline)
            Spacer()
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    /// A card's title, which opens the section the card is about.
    private func cardHeader(_ card: DashboardCard, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(card.title, systemImage: card.icon).font(.callout.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("card.\(card.rawValue)")
    }

    // MARK: - Alerts
    @ViewBuilder private var alertsCard: some View {
        let active = system.activeAlerts
        if !active.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                cardHeader(.alerts) { Navigator.shared.showActivity(.alerts) }
                ForEach(active.prefix(3)) { alert in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: alert.level.icon).foregroundStyle(alert.level.color)
                        Text(alert.message).font(.caption).lineLimit(typeSize.isAccessibilitySize ? 5 : 3)
                        Spacer(minLength: 4)
                        Text(alert.relativeTime).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if active.count > 3 {
                    Text("+ \(active.count - 3) more").font(.caption2.bold()).foregroundStyle(.secondary)
                }
            }
            .dashboardCard()
        }
    }

    // MARK: - System Card
    private var systemCard: some View {
        NavigationLink(destination: SystemSummaryDetailView(vm: vm)) {
            // At accessibility sizes the load averages move below the name.
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 0))
            layout {
                VStack(alignment: .leading, spacing: 6) {
                    Text(vm.systemInfo.hostname)
                        .font(.title2.bold())
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Image(systemName: "clock").foregroundStyle(.secondary).font(.caption)
                        Text("Up \(vm.systemInfo.formattedUptime)")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Text(vm.systemInfo.version)
                        .font(.caption).foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 5) {
                    Text("Load Average").font(.caption2).foregroundStyle(.tertiary)
                    HStack(spacing: 8) {
                        loadIndicator("1m",  value: vm.systemInfo.loadAvg1)
                        loadIndicator("5m",  value: vm.systemInfo.loadAvg5)
                        loadIndicator("15m", value: vm.systemInfo.loadAvg15)
                    }
                }
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        .padding(.leading, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func loadIndicator(_ label: String, value: Double) -> some View {
        VStack(spacing: 2) {
            Text(vm.systemInfo.isLoaded ? String(format: "%.2f", value) : "—")
                .font(.caption.monospacedDigit().bold())
                .foregroundStyle(value > 4 ? .red : value > 2 ? .orange : .primary)
            Text(label)
                .font(.system(size: 9, weight: .regular, design: .default))
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: - CPU + RAM Grid
    private var metricsGrid: some View {
        LazyVGrid(columns: cols, spacing: 16) {
            NavigationLink(destination: CPUDetailView(vm: vm)) {
                ringCard(value: vm.systemInfo.cpuUsage / 100, label: "CPU",
                         color: cpuColor(vm.systemInfo.cpuUsage),
                         sub: vm.systemInfo.isLoaded ? String(format: "Load %.2f", vm.systemInfo.loadAvg1) : "—",
                         isLoading: !vm.hasLoadedChartsOnce)
            }
            .buttonStyle(.plain)

            NavigationLink(destination: MemoryDetailView(vm: vm)) {
                ringCard(value: vm.systemInfo.memoryUsedFraction, label: "RAM",
                         color: .accentColor,
                         sub: vm.systemInfo.formattedMemory,
                         isLoading: !vm.hasLoadedChartsOnce)
            }
            .buttonStyle(.plain)
        }
    }

    // Sparklines are in CPUDetailView / MemoryDetailView, not on the dashboard cards.
    // `isLoading` covers the gap between the fast system.info path (clears the page
    // spinner) and the slow reporting-chart path that actually fills cpuUsage /
    // memoryUsedFraction — without it the ring briefly renders at a misleading 0%.
    private func ringCard(value: Double, label: String, color: Color, sub: String, isLoading: Bool) -> some View {
        VStack(spacing: 10) {
            if isLoading {
                ProgressView()
                    .controlSize(.large)
                    .frame(width: 120, height: 120)
                    .frame(maxWidth: .infinity)
            } else if !vm.systemInfo.isLoaded {
                // An empty ring would read as 0%.
                Text(label).font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(width: 120, height: 120)
                    .frame(maxWidth: .infinity)
            } else {
                CircularProgressRing(value: value, label: label, color: color)
                    .frame(width: 120, height: 120)
                    .frame(maxWidth: .infinity)
            }
            Text(isLoading ? "Loading…" : sub)
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Network Card
    @ViewBuilder private var networkCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardHeader(.network) { Navigator.shared.open(.network) }
            if let received = vm.received, let sent = vm.sent {
                HStack(spacing: 16) {
                    Label(NetworkInterface.rate(received), systemImage: "arrow.down")
                    Label(NetworkInterface.rate(sent), systemImage: "arrow.up")
                }
                .font(.subheadline.monospacedDigit())
            }
            if vm.networkSeries.isEmpty {
                Text("No data")
                    .font(.caption).foregroundStyle(.tertiary)
            } else {
                // Canvas-based sparkline — avoids the full Swift Charts pipeline
                // (LineMark construction, chart reconciliation, axis layout) on
                // every render that touches vm.networkSeries.
                NetworkDashSparkline(series: vm.networkSeries)
                    .equatable()  // skips body when series hasn't changed
                    .frame(height: 80)
                // Legend
                let colors: [Color] = [.blue, .orange, .green, .purple]
                HStack(spacing: 14) {
                    ForEach(Array(vm.networkSeries.enumerated()), id: \.offset) { idx, series in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(colors[idx % colors.count])
                                .frame(width: 8, height: 8)
                            Text(series.name.capitalized)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .dashboardCard()
    }

    // MARK: - Pool Health
    private var poolHealthSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardHeader(.pools) { Navigator.shared.open(.storage) }
            if storage.pools.isEmpty && !storage.failures.loaded.contains("pools") && storage.failures.items.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading pools…").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            } else if storage.pools.isEmpty {
                Text(storage.failures.loaded.contains("pools") ? "No pools found" : "Could not be loaded")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                VStack(spacing: 8) {
                    ForEach(storage.pools) { pool in
                        NavigationLink(destination: PoolDetailView(pool: pool)) {
                            poolMiniCard(pool)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func poolMiniCard(_ pool: StoragePool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: pool.status.icon)
                .foregroundStyle(pool.status.color)
                .font(.body)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(pool.name).font(.subheadline.weight(.semibold))
                    Spacer()
                    HealthBadge(status: pool.status)
                }
                CapacityBar(fraction: pool.usedFraction)
                HStack {
                    Text(pool.formattedUsed).font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.0f%% of %@", pool.usedFraction * 100, pool.formattedTotal))
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.quaternary)
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Temperature
    private var temperatureSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardHeader(.temperature) { Navigator.shared.open(.reporting) }
            if vm.temperatures.isEmpty {
                Text("No data").font(.caption).foregroundStyle(.tertiary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    if let latest = vm.liveTemperature ?? vm.temperatures.last?.value {
                        HStack {
                            Text(temperatureUnit.format(latest))
                                .font(.title3.bold().monospacedDigit())
                                .foregroundStyle(latest > 80 ? .red : latest > 60 ? .orange : .primary)
                            Text("current")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    // .equatable() — SwiftUI skips TemperatureChartView.body when
                    // vm.temperatures hasn't changed (e.g. on every system.info poll).
                    // Without this, Charts re-evaluates all marks on every ring update.
                    TemperatureChartView(data: vm.temperatures, unit: temperatureUnit)
                        .equatable()
                }
            }
        }
        .dashboardCard()
    }

    // MARK: - Color helpers
    // CPU changes color with load; RAM stays purple (high usage is normal with ZFS ARC)
    private func cpuColor(_ pct: Double) -> Color {
        pct > 85 ? .red : pct > 60 ? .orange : .blue
    }
}

private extension View {
    func dashboardCard() -> some View {
        padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - Canvas network sparkline (Dashboard network card)
/// Multi-series Canvas sparkline — replaces the Swift Charts Chart { LineMark }
/// that was in the network card.  Canvas draws directly via Core Graphics, so
/// there is no Charts framework pipeline (mark construction, axis layout,
/// reconciliation) on every render that touches vm.networkSeries.
/// Conforms to Equatable so .equatable() can skip body when series is unchanged.
private struct NetworkDashSparkline: View, Equatable {
    let series: [ReportingSeries]
    private let seriesColors: [Color] = [.blue, .orange, .green, .purple]

    var body: some View {
        Canvas { ctx, size in
            let allVals = series.flatMap { $0.points.map { $0.value / 1e6 } }
            let maxV    = allVals.max().map { max($0, 0.001) } ?? 0.001
            let h       = size.height

            for (idx, s) in series.enumerated() {
                guard s.points.count > 1 else { continue }
                let color = seriesColors[idx % seriesColors.count]
                let count = s.points.count
                let w     = size.width / CGFloat(count - 1)

                // Area fill for the first series only
                if idx == 0 {
                    var area = Path()
                    area.move(to: CGPoint(x: 0, y: h))
                    for (i, pt) in s.points.enumerated() {
                        area.addLine(to: CGPoint(x: CGFloat(i) * w,
                                                  y: h - h * CGFloat(pt.value / 1e6) / CGFloat(maxV)))
                    }
                    area.addLine(to: CGPoint(x: CGFloat(count - 1) * w, y: h))
                    area.closeSubpath()
                    ctx.fill(area, with: .color(color.opacity(0.12)))
                }

                // Line
                var line = Path()
                for (i, pt) in s.points.enumerated() {
                    let x = CGFloat(i) * w
                    let y = h - h * CGFloat(pt.value / 1e6) / CGFloat(maxV)
                    if i == 0 { line.move(to: CGPoint(x: x, y: y)) }
                    else       { line.addLine(to: CGPoint(x: x, y: y)) }
                }
                ctx.stroke(line, with: .color(color),
                           style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
        }
    }
}

// MARK: - Generic Metric Detail (CPU / RAM)
struct MetricDetailView: View {
    let title: String
    let icon: String
    let color: Color
    let headline: String
    let subtitle: String
    let history: [ReportingPoint]?
    let yLabel: String
    let yDomain: ClosedRange<Double>?

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    Image(systemName: icon)
                        .font(.largeTitle)
                        .foregroundStyle(color)
                        .frame(width: 44)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(headline).font(.title.bold().monospacedDigit())
                            .foregroundStyle(color)
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            if let h = history, !h.isEmpty {
                Section("History") {
                    Chart {
                        ForEach(Array(h.enumerated()), id: \.offset) { i, pt in
                            LineMark(x: .value("t", pt.time), y: .value(yLabel, pt.value))
                                .foregroundStyle(color)
                                .interpolationMethod(.catmullRom)
                            AreaMark(x: .value("t", pt.time), y: .value(yLabel, pt.value))
                                .foregroundStyle(color.opacity(0.15))
                                .interpolationMethod(.catmullRom)
                        }
                    }
                    .if(yDomain != nil) { $0.chartYScale(domain: yDomain!) }
                    .chartXAxis(.hidden)
                    .frame(height: 160)
                    .padding(.vertical, 4)
                }
            } else {
                Section("History") {
                    Text("No history available").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(title)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .listStyle(.insetGrouped)
    }
}

private extension View {
    @ViewBuilder func `if`<T: View>(_ condition: Bool, transform: (Self) -> T) -> some View {
        if condition { transform(self) } else { self }
    }
}

// MARK: - System Summary Detail (pushed from Dashboard system card)
struct SystemSummaryDetailView: View {
    @Environment(\.temperatureUnit) private var temperatureUnit
    let vm: DashboardViewModel

    var body: some View {
        List {
            Section("System") {
                LabeledContent("Hostname", value: vm.systemInfo.hostname)
                LabeledContent("Version",  value: vm.systemInfo.version)
                LabeledContent("Uptime",   value: vm.systemInfo.formattedUptime)
                    .monospacedDigit()
            }
            Section("Performance") {
                HStack {
                    Text("CPU Usage")
                    Spacer()
                    Text(String(format: "%.1f%%", vm.systemInfo.cpuUsage))
                        .foregroundStyle(vm.systemInfo.cpuUsage > 85 ? .red
                                       : vm.systemInfo.cpuUsage > 60 ? .orange : .primary)
                        .fontWeight(.medium)
                }
                HStack {
                    Text("Memory Used")
                    Spacer()
                    Text(vm.systemInfo.formattedMemory).fontWeight(.medium)
                }
            }
            Section("Load Average") {
                LabeledContent("1 min",  value: String(format: "%.2f", vm.systemInfo.loadAvg1))
                LabeledContent("5 min",  value: String(format: "%.2f", vm.systemInfo.loadAvg5))
                LabeledContent("15 min", value: String(format: "%.2f", vm.systemInfo.loadAvg15))
            }
            if !vm.cpuHistory.isEmpty {
                Section("CPU History") {
                    Chart {
                        ForEach(Array(vm.cpuHistory.enumerated()), id: \.offset) { i, pt in
                            LineMark(x: .value("t", pt.time), y: .value("CPU %", pt.value))
                                .foregroundStyle(.blue)
                                .interpolationMethod(.catmullRom)
                            AreaMark(x: .value("t", pt.time), y: .value("CPU %", pt.value))
                                .foregroundStyle(.blue.opacity(0.15))
                                .interpolationMethod(.catmullRom)
                        }
                    }
                    .chartYScale(domain: 0...100)
                    .chartXAxis(.hidden)
                    .frame(height: 120)
                }
            }
            if !vm.temperatures.isEmpty {
                Section("CPU Temperature") {
                    HStack {
                        Text("Current")
                        Spacer()
                        if let t = vm.temperatures.last?.value {
                            Text(temperatureUnit.format(t))
                                .foregroundStyle(t > 80 ? .red : t > 60 ? .orange : .primary)
                                .fontWeight(.medium)
                        }
                    }
                }
            }
        }
        .navigationTitle(vm.systemInfo.hostname)
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
    }
}

// MARK: - CPU Detail View
struct CPUDetailView: View {
    @Environment(\.temperatureUnit) private var temperatureUnit
    let vm: DashboardViewModel

    @State private var timeRange: ReportingViewModel.TimeRange = .hour
    @State private var displayHistory: [ReportingPoint] = []
    @State private var displayTempHistory: [ReportingPoint] = []
    @State private var isLoadingHistory = false
    @State private var cpuChartSelection: Date? = nil
    @State private var failures = LoadFailures()
    @State private var tempChartSelection: Date? = nil

    private var color: Color {
        vm.systemInfo.cpuUsage > 85 ? .red : vm.systemInfo.cpuUsage > 60 ? .orange : .blue
    }

    var body: some View {
        List {
            // Current usage header
            Section {
                HStack(spacing: 16) {
                    if !vm.hasLoadedChartsOnce {
                        ProgressView()
                            .frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Loading…")
                                .font(.title.bold())
                                .foregroundStyle(.secondary)
                            Text("Current CPU Usage")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } else {
                        ZStack {
                            Circle()
                                .stroke(Color.secondary.opacity(0.2), lineWidth: 8)
                            Circle()
                                .trim(from: 0, to: vm.systemInfo.cpuUsage / 100)
                                .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .frame(width: 56, height: 56)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(format: "%.1f%%", vm.systemInfo.cpuUsage))
                                .font(.title.bold().monospacedDigit())
                                .foregroundStyle(color)
                            Text("Current CPU Usage")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 10)
            }

            // Load averages
            Section("Load Average") {
                cpuLoadRow("1 Minute",   value: vm.systemInfo.loadAvg1)
                cpuLoadRow("5 Minutes",  value: vm.systemInfo.loadAvg5)
                cpuLoadRow("15 Minutes", value: vm.systemInfo.loadAvg15)
            }

            // CPU history chart
            Section("CPU History") {
                Picker("Time Range", selection: $timeRange) {
                    ForEach(ReportingViewModel.TimeRange.allCases, id: \.self) {
                        Text($0.label).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.vertical, 4)

                if isLoadingHistory {
                    HStack {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Text("Loading…").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.vertical, 8)
                } else if displayHistory.isEmpty {
                    Text("No data").font(.caption).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .center).padding(.vertical, 8)
                } else {
                    Chart {
                        if let date = cpuChartSelection,
                           let nearest = displayHistory.min(by: { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }) {
                            RuleMark(x: .value("Selected", nearest.time))
                                .foregroundStyle(.secondary.opacity(0.4))
                                .lineStyle(StrokeStyle(lineWidth: 1))
                                .annotation(position: .top, alignment: .leading, spacing: 4,
                                            overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                                    ChartPointTooltip(time: nearest.time,
                                                      entries: [(nil, String(format: "%.1f%%", nearest.value), color)])
                                }
                        }
                        ForEach(Array(displayHistory.enumerated()), id: \.offset) { _, pt in
                            LineMark(x: .value("Time", pt.time), y: .value("CPU %", pt.value))
                                .foregroundStyle(color)
                                .interpolationMethod(.catmullRom)
                            AreaMark(x: .value("Time", pt.time), y: .value("CPU %", pt.value))
                                .foregroundStyle(color.opacity(0.15))
                                .interpolationMethod(.catmullRom)
                        }
                    }
                    .chartYScale(domain: -2...102)
                    .rangeXAxis(for: timeRange)
                    .chartYAxis {
                        AxisMarks(values: [0, 25, 50, 75, 100]) { v in
                            AxisGridLine()
                            AxisValueLabel {
                                if let d = v.as(Double.self) {
                                    Text(String(format: "%.0f%%", d)).font(.caption2)
                                }
                            }
                        }
                    }
                    .chartXSelection(value: $cpuChartSelection)
                    .frame(height: 160)
                    .padding(.vertical, 4)
                }
            }

            // Temperature with time range
            if !displayTempHistory.isEmpty {
                Section("CPU Temperature") {
                    if let latest = displayTempHistory.last {
                        HStack {
                            Text("Current")
                            Spacer()
                            Text(temperatureUnit.format(latest.value))
                                .fontWeight(.medium).monospacedDigit()
                                .foregroundStyle(latest.value > 80 ? .red : latest.value > 60 ? .orange : .primary)
                        }
                    }
                    Chart {
                        if let date = tempChartSelection,
                           let nearest = displayTempHistory.min(by: { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }) {
                            RuleMark(x: .value("Selected", nearest.time))
                                .foregroundStyle(.secondary.opacity(0.4))
                                .lineStyle(StrokeStyle(lineWidth: 1))
                                .annotation(position: .top, alignment: .leading, spacing: 4,
                                            overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                                    ChartPointTooltip(time: nearest.time,
                                                      entries: [(nil, temperatureUnit.format(nearest.value), .orange)])
                                }
                        }
                        ForEach(Array(displayTempHistory.enumerated()), id: \.offset) { _, pt in
                            LineMark(x: .value("Time", pt.time), y: .value("Temperature", temperatureUnit.value(pt.value)))
                                .foregroundStyle(.orange)
                                .interpolationMethod(.catmullRom)
                            AreaMark(x: .value("Time", pt.time), y: .value("Temperature", temperatureUnit.value(pt.value)))
                                .foregroundStyle(.orange.opacity(0.15))
                                .interpolationMethod(.catmullRom)
                        }
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis {
                        AxisMarks(position: .leading) { v in
                            AxisGridLine()
                            AxisValueLabel {
                                if let d = v.as(Double.self) {
                                    Text(String(format: "%.0f°", d)).font(.caption2)
                                }
                            }
                        }
                    }
                    .chartXSelection(value: $tempChartSelection)
                    .chartPlotStyle { $0.clipped() }
                    .frame(height: 100)
                    .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("CPU Details")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .listStyle(.insetGrouped)
        .listSectionSpacing(.default)
        .tightTop()
        .loadFailures(failures)
        .task(id: timeRange) { await loadHistory() }
    }

    private func loadHistory() async {
        isLoadingHistory = true
        defer { isLoadingHistory = false }
        if timeRange == .hour && !vm.cpuHistory.isEmpty {
            failures = LoadFailures()
            displayHistory     = vm.cpuHistory
            displayTempHistory = vm.temperatures
        } else {
            async let cpuFetch  = attempt { try await vm.fetchCPUHistory(unit: timeRange.rawValue) }
            async let tempFetch = attempt { try await vm.fetchTemperatureHistory(unit: timeRange.rawValue) }
            let (cpu, temperature) = await (cpuFetch, tempFetch)
            guard !Task.isCancelled else { return }
            displayHistory     = failures.value("CPU history", cpu) ?? []
            displayTempHistory = failures.value("CPU temperature", temperature) ?? []
        }
    }

    private func cpuLoadRow(_ label: String, value: Double) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(String(format: "%.2f", value))
                .fontWeight(.medium).monospacedDigit()
                .foregroundStyle(value > 4 ? .red : value > 2 ? .orange : .primary)
        }
    }
}

// MARK: - Memory Detail View
struct MemoryDetailView: View {
    let vm: DashboardViewModel

    @State private var timeRange: ReportingViewModel.TimeRange = .hour
    @State private var displayMemHistory: [ReportingPoint] = []
    @State private var displayARCHistory: [ReportingPoint] = []
    @State private var isLoadingHistory = false
    @State private var memChartSelection: Date? = nil
    @State private var failures = LoadFailures()
    @State private var arcChartSelection: Date? = nil

    private var appsUsed: Int64 { max(0, vm.systemInfo.memoryUsed - vm.systemInfo.memoryZFSCache) }
    private var arcUsed:  Int64 { vm.systemInfo.memoryZFSCache }
    private var free:     Int64 { max(0, vm.systemInfo.memoryTotal - vm.systemInfo.memoryUsed) }
    private var total:    Int64 { vm.systemInfo.memoryTotal }

    private func frac(_ bytes: Int64) -> Double {
        guard total > 0 else { return 0 }
        return Double(bytes) / Double(total)
    }
    private func fmt(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary)
    }
    private var ramColor: Color { .accentColor }

    var body: some View {
        List {
            // Header
            Section {
                HStack(spacing: 16) {
                    if !vm.hasLoadedChartsOnce {
                        ProgressView()
                            .frame(width: 38, height: 38)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Loading…")
                                .font(.title2.bold())
                                .foregroundStyle(.secondary)
                            Text(vm.systemInfo.formattedMemory)
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } else {
                        Image(systemName: "memorychip")
                            .font(.largeTitle).foregroundStyle(ramColor)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(vm.systemInfo.formattedMemory)
                                .font(.title2.bold().monospacedDigit())
                                .foregroundStyle(ramColor)
                            Text(String(format: "%.0f%% used", vm.systemInfo.memoryUsedFraction * 100))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 10)
            }

            // Breakdown
            Section("Memory Breakdown") {
                if !vm.hasLoadedChartsOnce {
                    HStack {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Text("Loading…").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.vertical, 8)
                } else {
                    memRow("Apps & OS",      bytes: appsUsed, color: .blue)
                    if arcUsed > 0 {
                        memRow("ZFS ARC Cache", bytes: arcUsed, color: .orange)
                    }
                    memRow("Free",           bytes: free,     color: .green)

                    // scaleEffect instead of GeometryReader — GPU affine transform,
                    // no layout measurement pass.  Same as the CapacityBar fix.
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 6).fill(Color.green.opacity(0.55))
                        Rectangle().fill(Color.orange)
                            .scaleEffect(x: CGFloat(max(0, min(1, frac(vm.systemInfo.memoryUsed)))),
                                         anchor: .leading)
                        Rectangle().fill(Color.blue)
                            .scaleEffect(x: CGFloat(max(0, min(1, frac(appsUsed)))),
                                         anchor: .leading)
                    }
                    .frame(height: 12)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .padding(.vertical, 4)
                }
            }

            // Memory usage history with range picker
            Section {
                Picker("Time Range", selection: $timeRange) {
                    ForEach(ReportingViewModel.TimeRange.allCases, id: \.self) {
                        Text($0.label).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.vertical, 4)

                if isLoadingHistory {
                    HStack {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Text("Loading…").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.vertical, 8)
                } else if displayMemHistory.isEmpty {
                    Text("No data").font(.caption).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .center).padding(.vertical, 8)
                } else {
                    Chart {
                        if let date = memChartSelection,
                           let nearest = displayMemHistory.min(by: { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }) {
                            RuleMark(x: .value("Selected", nearest.time))
                                .foregroundStyle(.secondary.opacity(0.4))
                                .lineStyle(StrokeStyle(lineWidth: 1))
                                .annotation(position: .top, alignment: .leading, spacing: 4,
                                            overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                                    ChartPointTooltip(time: nearest.time,
                                                      entries: [(nil, String(format: "%.2f GB", nearest.value / 1e9), ramColor)])
                                }
                        }
                        ForEach(Array(displayMemHistory.enumerated()), id: \.offset) { _, pt in
                            LineMark(x: .value("Time", pt.time), y: .value("GB", pt.value / 1e9))
                                .foregroundStyle(ramColor).interpolationMethod(.catmullRom)
                            AreaMark(x: .value("Time", pt.time), y: .value("GB", pt.value / 1e9))
                                .foregroundStyle(ramColor.opacity(0.15)).interpolationMethod(.catmullRom)
                        }
                    }
                    .rangeXAxis(for: timeRange)
                    .chartYAxis {
                        AxisMarks { v in
                            AxisGridLine()
                            AxisValueLabel {
                                if let d = v.as(Double.self) {
                                    Text(String(format: "%.1f GB", d)).font(.caption2)
                                }
                            }
                        }
                    }
                    .chartXSelection(value: $memChartSelection)
                    .frame(height: 160)
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Usage History")
            }

            // ZFS ARC history
            if !displayARCHistory.isEmpty {
                Section("ZFS ARC History") {
                    if arcUsed > 0 {
                        HStack {
                            Text("Current ARC Size")
                            Spacer()
                            Text(fmt(arcUsed)).fontWeight(.medium).monospacedDigit().foregroundStyle(.orange)
                        }
                    }
                    Chart {
                        if let date = arcChartSelection,
                           let nearest = displayARCHistory.min(by: { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }) {
                            RuleMark(x: .value("Selected", nearest.time))
                                .foregroundStyle(.secondary.opacity(0.4))
                                .lineStyle(StrokeStyle(lineWidth: 1))
                                .annotation(position: .top, alignment: .leading, spacing: 4,
                                            overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                                    ChartPointTooltip(time: nearest.time,
                                                      entries: [(nil, String(format: "%.2f GB", nearest.value / 1e9), .orange)])
                                }
                        }
                        ForEach(Array(displayARCHistory.enumerated()), id: \.offset) { _, pt in
                            LineMark(x: .value("Time", pt.time), y: .value("GB", pt.value / 1e9))
                                .foregroundStyle(Color.orange).interpolationMethod(.catmullRom)
                            AreaMark(x: .value("Time", pt.time), y: .value("GB", pt.value / 1e9))
                                .foregroundStyle(Color.orange.opacity(0.15)).interpolationMethod(.catmullRom)
                        }
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis {
                        AxisMarks { v in
                            AxisGridLine()
                            AxisValueLabel {
                                if let d = v.as(Double.self) {
                                    Text(String(format: "%.1f GB", d)).font(.caption2)
                                }
                            }
                        }
                    }
                    .chartXSelection(value: $arcChartSelection)
                    .frame(height: 100)
                    .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Memory Details")
        .toolbarTitleDisplayMode(.inline)
        .activityButton()
        .listStyle(.insetGrouped)
        .listSectionSpacing(.default)
        .tightTop()
        .loadFailures(failures)
        .task(id: timeRange) { await loadHistory() }
    }

    private func loadHistory() async {
        isLoadingHistory = true
        defer { isLoadingHistory = false }
        if timeRange == .hour && !vm.memoryHistory.isEmpty {
            failures = LoadFailures()
            displayMemHistory = vm.memoryHistory
            displayARCHistory = vm.arcHistory
        } else {
            async let memFetch = attempt { try await vm.fetchMemoryHistory(unit: timeRange.rawValue, memTotal: vm.systemInfo.memoryTotal) }
            async let arcFetch = attempt { try await vm.fetchARCHistory(unit: timeRange.rawValue) }
            let (memory, cache) = await (memFetch, arcFetch)
            guard !Task.isCancelled else { return }
            displayMemHistory = failures.value("memory history", memory) ?? []
            displayARCHistory = failures.value("ZFS cache history", cache) ?? []
        }
    }

    private func memRow(_ label: String, bytes: Int64, color: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(label)
            Spacer()
            Text(fmt(bytes)).foregroundStyle(.secondary).monospacedDigit()
            Text(String(format: "(%.0f%%)", frac(bytes) * 100))
                .font(.caption).foregroundStyle(.tertiary).monospacedDigit()
        }
    }
}

// MARK: - Range axis helper (shared by CPU + Memory detail views)
private extension View {
    func rangeXAxis(for range: ReportingViewModel.TimeRange) -> some View {
        self.chartXAxis {
            switch range {
            case .hour:
                AxisMarks(values: .stride(by: .minute, count: 15)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            case .day:
                AxisMarks(values: .stride(by: .hour, count: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour())
                }
            case .week:
                AxisMarks(values: .stride(by: .day, count: 1)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated))
                }
            case .month, .year:
                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: range == .year ? .dateTime.month(.abbreviated) : .dateTime.month(.abbreviated).day())
                }
            }
        }
    }
}

// MARK: - Server Switcher Sheet
struct ServerSwitcherSheet: View {
    let settings: SettingsViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showAddServer = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(settings.servers) { server in
                        Button {
                            Haptics.selection()
                            settings.switchToServer(server)
                            dismiss()
                        } label: {
                            HStack(spacing: 14) {
                                ZStack {
                                    Circle()
                                        .fill(server.id == settings.activeServerID
                                              ? Color.accentColor.opacity(0.15)
                                              : Color.secondary.opacity(0.1))
                                        .frame(width: 36, height: 36)
                                    Image(systemName: "server.rack")
                                        .foregroundStyle(server.id == settings.activeServerID ? Color.accentColor : .secondary)
                                        .font(.system(size: 14))
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.displayName)
                                        .fontWeight(server.id == settings.activeServerID ? .semibold : .regular)
                                        .foregroundStyle(.primary)
                                    if !server.hostURL.isEmpty {
                                        Text(server.hostURL)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                if server.id == settings.activeServerID {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section {
                    Button {
                        showAddServer = true
                    } label: {
                        Label("Add Server", systemImage: "plus.circle.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Servers")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showAddServer) {
                ServerEditSheet(mode: .add) { profile in
                    settings.addServer(profile)
                    if settings.servers.count == 1 {
                        settings.switchToServer(profile)
                    }
                }
                .environment(settings)
            }
        }
        .presentationDetents([.medium, .large])
    }
}

#Preview {
    DashboardView()
        .environment(DashboardViewModel())
        .environment(StorageViewModel())
        .environment(SystemViewModel())
        .environment(SettingsViewModel())
}
