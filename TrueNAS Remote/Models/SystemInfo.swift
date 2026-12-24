import Foundation

// MARK: - System Info
struct SystemInfo {
    var version: String       = "—"
    var hostname: String      = "—"
    var uptimeSeconds: TimeInterval = 0
    var cpuUsage: Double      = 0      // 0–100
    var memoryUsed: Int64     = 0      // bytes
    var memoryTotal: Int64    = 0      // bytes
    var memoryZFSCache: Int64 = 0      // bytes
    var memoryServices: Int64 = 0      // bytes
    var loadAvg1:  Double     = 0
    var loadAvg5:  Double     = 0
    var loadAvg15: Double     = 0
    var platform: String      = "Generic"
    var serialNumber: String  = "—"

    /// False until the server has answered.
    var isLoaded: Bool { memoryTotal > 0 }

    var memoryUsedFraction: Double {
        guard memoryTotal > 0 else { return 0 }
        return Double(memoryUsed) / Double(memoryTotal)
    }
    var memoryUsedPercent: Double { memoryUsedFraction * 100 }

    var formattedUptime: String {
        guard isLoaded else { return "—" }
        let total = Int(uptimeSeconds)
        let d = total / 86400
        let h = (total % 86400) / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if d > 0 { return "\(d)d \(h)h \(m)m" }
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m \(s)s" }
        return "\(s)s"
    }

    var formattedMemory: String {
        isLoaded ? "\(fmt(memoryUsed)) / \(fmt(memoryTotal))" : "—"
    }

    private func fmt(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .binary)
    }
}

// MARK: - Reporting chart point
// Equatable so TemperatureChartView / NetworkChartCard can skip body re-eval
// via .equatable() when data hasn't changed (avoids re-running Charts pipeline
// on every system.info poll).  UUID ids are stable per-array-instance so
// auto-synthesised == gives correct semantics: same array → equal; new fetch → unequal.
struct ReportingPoint: Identifiable, Equatable {
    let id  = UUID()
    let time: Date
    let value: Double
    var label: String = ""
}

// MARK: - Named series (multiple lines on one chart)
struct ReportingSeries: Identifiable, Equatable {
    let id = UUID()
    let name: String
    var points: [ReportingPoint]
    var color: String = ""

    /// The server's name for it, in words.
    var label: String {
        switch name {
        case "shortterm": "1 min"
        case "midterm":   "5 min"
        case "longterm":  "15 min"
        default:          name.prefix(1).uppercased() + name.dropFirst()
        }
    }

    func scaled(by factor: Double) -> ReportingSeries { converted { $0 * factor } }
    func converted(_ change: (Double) -> Double) -> ReportingSeries {
        ReportingSeries(name: name, points: points.map { ReportingPoint(time: $0.time, value: change($0.value)) })
    }
}
