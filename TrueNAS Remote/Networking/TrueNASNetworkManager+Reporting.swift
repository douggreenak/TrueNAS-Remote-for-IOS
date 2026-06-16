import Foundation

extension TrueNASNetworkManager {

    enum ReportingGraph: String {
        case cpu        = "cpu"
        case memory     = "memory"
        case load       = "load"
        case interface  = "interface"
        case disk       = "disk"          // was "diskio" — requires identifier (full disk string from reporting.graphs)
        case arcsize    = "arcsize"
        case arcresult  = "arcresult"    // ARC hit/miss rate — valid in 25.x but may return error if no ARC data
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
            case .arcresult: return "ZFS ARC Hit Rate"
            case .cputemp:   return "CPU Temperature"
            case .uptime:    return "Uptime"
            }
        }
    }

    /// Returns [ReportingSeries] — one per named graph line.
    ///
    /// JSON-RPC method: reporting.get_data
    /// Params: [[{"name": "cpu"}]] or [[{"name": "cpu"}], {"unit": "HOURLY"}] —
    ///   params[0] is the array of graph descriptors. The old {"graphs":[…]}
    ///   wrapper is INVALID in TrueNAS 25.x; use [[…]] instead.
    /// Response rows: [[timestamp, val0, val1, …]] — row[0] is Unix timestamp,
    /// legend[0] is always "time" and is skipped.
    ///
    /// The exact key/enum this server build expects for time-range selection
    /// (params[1]) could not be verified live — this network has no route to
    /// the TrueNAS box from the dev machine. So this tries the unit-aware form
    /// first and falls back to the bare single-param form (confirmed working)
    /// if that errors or yields no usable points, so CPU/RAM/memory charts can
    /// never regress to empty even if the unit format guess is wrong.
    func fetchReporting(
        graph: ReportingGraph,
        identifier: String? = nil,
        unit: String = "HOURLY"
    ) async throws -> [ReportingSeries] {

        // ── Response ──────────────────────────────────────────────────────
        struct Response: Decodable {
            let name: String
            let data: [[Double?]]?
            let legend: [String]?
        }

        // Decode + process the (potentially large) time-series payload off-actor
        // so the actor stays free for other concurrent calls during chart updates.
        func decode(_ raw: Data) async -> [ReportingSeries] {
            await Task.detached {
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
            }.value
        }

        // Build params: [[{"name": "cpu"}]] or [[{"name": "interface", "identifier": "em0"}]]
        // Omit "identifier" key entirely when nil (don't send "identifier": null)
        var graphItem: [String: Any] = ["name": graph.rawValue]
        if let id = identifier { graphItem["identifier"] = id }
        let bareParams = try JSONSerialization.data(withJSONObject: [[graphItem]])

        // Attempt 1: with the time-range query option.
        let withUnitParams = try JSONSerialization.data(withJSONObject: [[graphItem], ["unit": unit]])
        if let raw = try? await call(method: "reporting.get_data", params: withUnitParams) {
            let series = await decode(raw)
            if series.contains(where: { !$0.points.isEmpty }) { return series }
        }

        // Attempt 2 (fallback): bare form, ignores `unit` but always works.
        let raw = try await call(method: "reporting.get_data", params: bareParams)
        return await decode(raw)
    }
}
