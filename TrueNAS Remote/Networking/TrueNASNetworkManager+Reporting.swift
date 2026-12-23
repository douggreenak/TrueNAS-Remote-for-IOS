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

        // ── Response ──────────────────────────────────────────────────────
        struct Response: Decodable {
            let name: String
            let data: [[Double?]]?
            let legend: [String]?
        }

        // Decode + process the (potentially large) time-series payload off-actor
        // so the actor stays free for other concurrent calls during chart updates.
        func decode(_ raw: Data) async -> [ReportingSeries] {
            let work = Task.detached { () -> [ReportingSeries] in
                let decoder = JSONDecoder()
                guard let results = try? decoder.decode([Response].self, from: raw),
                      let first   = results.first,
                      let rows    = first.data,
                      !rows.isEmpty
                else { return [] }

                let names = Array((first.legend ?? ["time", "value"]).dropFirst())
                var series: [ReportingSeries] = names.map { ReportingSeries(name: $0, points: []) }

                for row in rows {
                    guard row.count > 1, let ts = row.first, let timestamp = ts else { continue }
                    let t = Date(timeIntervalSince1970: timestamp)
                    for (i, val) in row.dropFirst().enumerated() {
                        if i < series.count, let v = val {
                            series[i].points.append(ReportingPoint(time: t, value: v))
                        }
                    }
                }
                return series
            }
            return await work.value
        }

        // Build params: [[{"name": "cpu"}]] or [[{"name": "interface", "identifier": "em0"}]]
        // Omit "identifier" key entirely when nil (don't send "identifier": null)
        var graphItem: [String: Any] = ["name": graph]
        if let id = identifier { graphItem["identifier"] = id }
        let params = try JSONSerialization.data(withJSONObject: [[graphItem], ["unit": unit]])
        let raw = try await call(method: "reporting.get_data", params: params)
        return await decode(raw)
    }
}
