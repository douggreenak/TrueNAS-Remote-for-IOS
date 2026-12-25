import Foundation

extension TrueNASNetworkManager {

    enum ReportingGraph: String {
        case cpu        = "cpu"
        case memory     = "memory"
        case load       = "load"
        case interface  = "interface"
        case disk       = "disk"          // was "diskio" — requires identifier (full disk string from reporting.graphs)
        case arcsize    = "arcsize"
        case cputemp    = "cputemp"
        case uptime     = "uptime"

        var title: String {
            switch self {
            case .cpu:       return "CPU Usage"
            case .memory:    return "Memory"
            case .load:      return "System Load"
            case .interface: return "Network I/O"
            case .disk:      return "Disk I/O"
            case .arcsize:   return "ZFS ARC Size"
            case .cputemp:   return "CPU Temperature"
            case .uptime:    return "Uptime"
            }
        }
    }

    /// Returns [ReportingSeries] — one per named graph line.
    ///
    /// JSON-RPC method: reporting.get_data
    /// Params: [[{"name": "cpu"}]] or [[{"name": "cpu"}], {"unit": "HOUR"}] —
    ///   params[0] is the array of graph descriptors. The old {"graphs":[…]}
    ///   wrapper is INVALID in TrueNAS 25.x; use [[…]] instead.
    /// Response rows: [[timestamp, val0, val1, …]] — row[0] is Unix timestamp,
    /// legend[0] is always "time" and is skipped.
    /// `unit` is HOUR, DAY, WEEK, MONTH or YEAR.
    func fetchReporting(
        graph: ReportingGraph,
        identifier: String? = nil,
        unit: String = "HOUR"
    ) async throws -> [ReportingSeries] {
        try await fetchReporting(named: graph.rawValue, identifier: identifier, unit: unit)
    }

    func fetchReporting(named graph: String, identifier: String?, unit: String) async throws -> [ReportingSeries] {
        // Build params: [[{"name": "cpu"}]] or [[{"name": "interface", "identifier": "em0"}]]
        // Omit "identifier" key entirely when nil (don't send "identifier": null)
        var graphItem: [String: Any] = ["name": graph]
        if let id = identifier { graphItem["identifier"] = id }
        let params = try JSONSerialization.data(withJSONObject: [[graphItem], ["unit": unit]])
        let raw = try await call(method: "reporting.get_data", params: params)
        // Off the actor, which stays free for other calls while a large answer is read.
        return try await Task.detached { try Self.series(from: raw) }.value
    }

    private nonisolated struct Response: Decodable {
        let data: [[Double?]]?
        let legend: [String]?
    }

    private nonisolated static func series(from raw: Data) throws -> [ReportingSeries] {
        let results: [Response]
        do { results = try JSONDecoder().decode([Response].self, from: raw) } catch { throw NetworkError.decodingError(error.localizedDescription) }
        guard let first = results.first, let rows = first.data, !rows.isEmpty else { return [] }
        // The first column is the time.
        var series = (first.legend ?? ["time", "value"]).dropFirst().map { ReportingSeries(name: $0, points: []) }
        for row in rows {
            guard row.count > 1, let start = row[0] else { continue }
            let time = Date(timeIntervalSince1970: start)
            for (i, value) in row.dropFirst().enumerated() where i < series.count {
                if let value { series[i].points.append(ReportingPoint(time: time, value: value)) }
            }
        }
        return series
    }
}
