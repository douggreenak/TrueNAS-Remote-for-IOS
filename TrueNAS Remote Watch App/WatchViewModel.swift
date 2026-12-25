import Foundation
import Observation

// MARK: - Shared data contract
// WatchPayload and WatchPool are defined identically on both sides of the
// WatchConnectivity bridge (here in the Watch target, and in WatchSyncManager.swift
// in the iOS target).  The Codable layout must stay in sync — JSON is the wire format.

struct WatchPayload: Codable {
    var hostname:   String
    var cpuPercent: Double      // 0–100
    var memPercent: Double      // 0–100
    var poolsOK:    Bool
    var alertCount: Int
    var tempC:      Double?     // CPU temperature °C; nil if reporting data not yet loaded
    var isFahrenheit: Bool?     // the unit to show it in; nil from older versions of the app
    var pools:      [WatchPool]
    var timestamp:  Date

    /// The CPU temperature in the unit chosen on the iPhone.
    var temperature: String? {
        tempC.map { isFahrenheit == true ? String(format: "%.0f°F", $0 * 9 / 5 + 32) : String(format: "%.0f°C", $0) }
    }
}

struct WatchPool: Codable {
    var name:        String
    var statusOK:    Bool
    var usedPercent: Double     // 0–100
}

// MARK: - ViewModel

@Observable
final class WatchViewModel {
    var payload:     WatchPayload? = nil
    var lastUpdated: Date?         = nil

    #if DEBUG
    /// `-demoMode YES` shows made-up values, with `-demoFahrenheit YES` in that unit.
    init() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "demoMode") else { return }
        payload = WatchPayload(hostname: "demo-nas", cpuPercent: 23, memPercent: 61, poolsOK: false, alertCount: 2, tempC: 47,
                               isFahrenheit: defaults.bool(forKey: "demoFahrenheit"),
                               pools: [WatchPool(name: "tank", statusOK: true, usedPercent: 62), WatchPool(name: "vault", statusOK: false, usedPercent: 91)],
                               timestamp: Date())
        lastUpdated = Date()
    }
    #endif

    /// true when no data has been received, or the last update was >5 minutes ago
    var isStale: Bool {
        guard let t = lastUpdated else { return true }
        return Date().timeIntervalSince(t) > 300
    }
}
