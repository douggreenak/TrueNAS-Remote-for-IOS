import Foundation
import Observation

@Observable
class ReportingViewModel {
    enum TimeRange: String, CaseIterable {
        case hour  = "HOUR"
        case day   = "DAY"
        case week  = "WEEK"
        case month = "MONTH"
        case year  = "YEAR"
        var label: String {
            switch self { case .hour: return "1h"; case .day: return "24h"; case .week: return "7d"; case .month: return "30d"; case .year: return "1y" }
        }
    }

    var selectedRange     = TimeRange.hour
    var cpuSeries         : [ReportingSeries] = []
    var memorySeries      : [ReportingSeries] = []
    var networkSeries     : [ReportingSeries] = []
    var diskSeries        : [ReportingSeries] = []
    var arcSeries         : [ReportingSeries] = []
    var tempSeries        : [ReportingSeries] = []
    var loadSeries        : [ReportingSeries] = []
    var isLoading         = false
    var errorMessage      : String?
    var failures = LoadFailures()
    // Populated on first refresh from the server's interface list
    var selectedInterface = ""

    @ObservationIgnored private let network = TrueNASNetworkManager.shared
    /// Timestamp of last successful core-graph refresh.
    @ObservationIgnored private var lastLoaded    : Date?
    /// Range that was active during the last successful refresh.
    /// A range change forces a re-fetch even if the data is still fresh.
    @ObservationIgnored private var lastLoadedRange: TimeRange?

    /// Full refresh: CPU, memory, ARC, temperature, load, and network charts.
    /// Skips the network fetch if data is fresh (< 60 s) AND the selected
    /// range has not changed since the last fetch, unless `force` is `true`.
    /// Range changes always trigger a re-fetch regardless of freshness.
    func refresh(force: Bool = false) async {
        if !force,
           let last = lastLoaded,
           Date().timeIntervalSince(last) < 60,
           lastLoadedRange == selectedRange { return }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }

        // ── Core graphs (always present) ──────────────────────────────────
        let unit = selectedRange.rawValue
        async let cpu = attempt { try await network.fetchReporting(graph: .cpu, unit: unit) }
        async let mem = attempt { try await network.fetchReporting(graph: .memory, unit: unit) }
        async let arc = attempt { try await network.fetchReporting(graph: .arcsize, unit: unit) }
        async let temp = attempt { try await network.fetchReporting(graph: .cputemp, unit: unit) }
        async let load = attempt { try await network.fetchReporting(graph: .load, unit: unit) }
        if let value = failures.value("CPU usage", await cpu) { cpuSeries = value }
        if let value = failures.value("memory", await mem) { memorySeries = value }
        if let value = failures.value("ARC size", await arc) { arcSeries = value }
        if let value = failures.value("CPU temperature", await temp) { tempSeries = value }
        if let value = failures.value("system load", await load) { loadSeries = value }
        if failures.isComplete {
            lastLoaded      = Date()
            lastLoadedRange = selectedRange
        }

        // ── Network graph — discover interface if not yet set ─────────────
        do {
            _ = failures.value("network traffic", Result<Void, any Error>.success(()))
            if selectedInterface.isEmpty {
                let ifaces = try await network.fetchInterfaces()
                selectedInterface = ifaces.first(where: { $0.linkState })?.name
                                 ?? ifaces.first?.name ?? ""
            }
            if !selectedInterface.isEmpty {
                networkSeries = try await network.fetchReporting(
                    graph: .interface, identifier: selectedInterface,
                    unit: selectedRange.rawValue
                )
            }
        } catch {
            networkSeries = []
            _ = failures.value("network traffic", Result<Void, any Error>.failure(error))
        }
    }

    /// Clears all staleness timestamps and the cached interface name so the
    /// next tab visit forces a fresh fetch from the new server.
    func invalidateCache() {
        lastLoaded      = nil
        lastLoadedRange = nil
        selectedInterface = ""
    }
}
