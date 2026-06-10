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
    var pools:      [WatchPool]
    var timestamp:  Date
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

    /// true when no data has been received, or the last update was >5 minutes ago
    var isStale: Bool {
        guard let t = lastUpdated else { return true }
        return Date().timeIntervalSince(t) > 300
    }
}
