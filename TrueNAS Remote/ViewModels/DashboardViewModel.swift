import Foundation
import Observation

@Observable
class DashboardViewModel {
    var systemInfo      = SystemInfo()
    var temperatures    : [ReportingPoint] = []
    var cpuHistory      : [ReportingPoint] = []
    var memoryHistory   : [ReportingPoint] = []   // "used" bytes over time
    var arcHistory      : [ReportingPoint] = []   // ZFS ARC size over time
    var networkSeries   : [ReportingSeries] = []
    var isLoading       = false
    var isLoadingCharts = false   // true while background reporting fetch is running
    var hasLoadedChartsOnce = false   // false until refreshCharts() completes once — gates ring/gauge placeholders
    var errorMessage    : String?
    var failures = LoadFailures()

    @ObservationIgnored private let network = TrueNASNetworkManager.shared
    /// Cached after first discovery so subsequent polls skip the extra interface fetch.
    @ObservationIgnored private var cachedPrimaryInterface: String?

    // MARK: - Fast path

    /// Fetches `system.info` and returns quickly so rings, hostname, uptime
    /// and load averages appear in the UI within ~0.5 s.
    /// Chart data is then loaded in a separate background Task so it does not
    /// block `isLoading` — the spinner stops as soon as basic info is ready.
    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            var newInfo = try await network.fetchSystemInfo()
            // Preserve live metrics so gauges don't flash to 0 during the
            // window between the fast path completing and refreshCharts() filling them in.
            newInfo.cpuUsage       = systemInfo.cpuUsage
            newInfo.memoryUsed     = systemInfo.memoryUsed
            newInfo.memoryZFSCache = systemInfo.memoryZFSCache
            newInfo.memoryServices = systemInfo.memoryServices
            systemInfo = newInfo
            _ = failures.value("system information", Result<Void, any Error>.success(()))
        } catch {
            _ = failures.value("system information", Result<Void, any Error>.failure(error))
            errorMessage = error.localizedDescription
            return
        }

        // Kick off chart loading in the background; does NOT hold up isLoading.
        if !isLoadingCharts {
            Task { await self.refreshCharts() }
        }
    }

    // MARK: - Slow path (reporting charts)

    /// Fetches all reporting series (CPU, memory, temperature, ARC, network)
    /// and updates chart arrays + ring values when data arrives.
    /// Called automatically from refresh() and safe to call directly for a
    /// chart-only refresh (e.g. pull-to-refresh from the detail views).
    func refreshCharts() async {
        guard !isLoadingCharts else { return }
        isLoadingCharts = true   // render 1: loading spinner appears

        // Snapshot total memory so the Task body doesn't race with a concurrent refresh()
        let memTotal = systemInfo.memoryTotal

        async let cpuFetch   = attempt { try await network.fetchReporting(graph: .cpu,     unit: "HOUR") }
        async let memFetch   = attempt { try await network.fetchReporting(graph: .memory,  unit: "HOUR") }
        async let tempFetch  = attempt { try await network.fetchReporting(graph: .cputemp, unit: "HOUR") }
        async let arcFetch   = attempt { try await network.fetchReporting(graph: .arcsize, unit: "HOUR") }

        let cpuData  = failures.value("CPU usage", await cpuFetch) ?? []
        let memData  = failures.value("memory", await memFetch) ?? []
        let tempData = failures.value("CPU temperature", await tempFetch) ?? []
        let arcData  = failures.value("ARC size", await arcFetch) ?? []

        // --- Pre-compute all new values into locals (no @Observable mutations yet) ---
        let cpuSeries   = cpuData.first(where: { $0.name == "cpu" }) ?? cpuData.first
        let availSeries = memData.first(where: { $0.name.lowercased() == "available" }) ?? memData.first
        let arcSeries   = arcData.first(where: { $0.name.lowercased().contains("arc") }) ?? arcData.first
        let tempSeries  = tempData.first(where: { $0.name == "cpu" }) ?? tempData.first

        let total = Double(memTotal)
        let newMemHist: [ReportingPoint]? = availSeries.map { s in
            s.points.map { ReportingPoint(time: $0.time, value: max(0, total - $0.value)) }
        }
        let newMemUsed: Int64? = availSeries.map { s in
            max(0, memTotal - Int64(max(0, s.points.last?.value ?? 0)))
        }
        let newArcCache: Int64? = arcSeries.map { s in
            Int64(max(0, s.points.last?.value ?? 0))
        }

        // Network sparkline — may need an extra await for interface discovery
        var newNetSeries: [ReportingSeries] = []
        do {
            if cachedPrimaryInterface == nil {
                let ifaces = try await network.fetchInterfaces()
                cachedPrimaryInterface = (ifaces.first(where: { $0.linkState }) ?? ifaces.first)?.name
            }
            if let name = cachedPrimaryInterface {
                newNetSeries = try await network.fetchReporting(
                    graph: .interface, identifier: name, unit: "HOUR"
                )
            }
            _ = failures.value("network traffic", Result<Void, any Error>.success(()))
        } catch {
            _ = failures.value("network traffic", Result<Void, any Error>.failure(error))
        }

        // --- Commit ALL changes in ONE synchronous block → ONE SwiftUI render ---
        // Previously, each individual assignment (cpuHistory, systemInfo.cpuUsage,
        // memoryHistory, …) fired its own view-update notification because they were
        // spread across multiple async continuations.  Grouping them here (no awaits
        // between any of these lines) lets @Observable coalesce them into a single
        // render pass, cutting chart-completion renders from ~4 down to 2.
        if let pts = cpuSeries?.points,       !pts.isEmpty { cpuHistory              = pts }
        if let v   = cpuSeries?.points.last?.value          { systemInfo.cpuUsage     = v   }
        if let pts = newMemHist,               !pts.isEmpty { memoryHistory           = pts }
        if let v   = newMemUsed                              { systemInfo.memoryUsed   = v   }
        if let pts = arcSeries?.points,        !pts.isEmpty { arcHistory              = pts }
        if let v   = newArcCache                             { systemInfo.memoryZFSCache = v }
        if let pts = tempSeries?.points,       !pts.isEmpty { temperatures            = pts }
        if !newNetSeries.isEmpty   { networkSeries   = newNetSeries }
        isLoadingCharts = false   // render 2: spinner clears + all chart data visible
        hasLoadedChartsOnce = true
    }

    // MARK: - Server switch

    /// Called when the active server changes so cached per-server state is cleared.
    func resetCaches() {
        cachedPrimaryInterface = nil
        hasLoadedChartsOnce = false
    }

    // MARK: - Range-aware chart history (for detail views, #11)

    func fetchCPUHistory(unit: String) async -> [ReportingPoint] {
        let data = (try? await network.fetchReporting(graph: .cpu, unit: unit)) ?? []
        return (data.first(where: { $0.name == "cpu" }) ?? data.first)?.points ?? []
    }

    func fetchMemoryHistory(unit: String, memTotal: Int64) async -> [ReportingPoint] {
        let data = (try? await network.fetchReporting(graph: .memory, unit: unit)) ?? []
        let avail = (data.first(where: { $0.name.lowercased() == "available" }) ?? data.first)?.points ?? []
        let total = Double(memTotal)
        return avail.map { ReportingPoint(time: $0.time, value: max(0, total - $0.value)) }
    }

    func fetchARCHistory(unit: String) async -> [ReportingPoint] {
        let data = (try? await network.fetchReporting(graph: .arcsize, unit: unit)) ?? []
        return (data.first(where: { $0.name.lowercased().contains("arc") }) ?? data.first)?.points ?? []
    }

    func fetchTemperatureHistory(unit: String) async -> [ReportingPoint] {
        let data = (try? await network.fetchReporting(graph: .cputemp, unit: unit)) ?? []
        return (data.first(where: { $0.name == "cpu" }) ?? data.first)?.points ?? []
    }
}
